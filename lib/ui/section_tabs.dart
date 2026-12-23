import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/model.dart';
import '../domain/pairing.dart';
import '../domain/section_placement.dart' show movedOut;
import 'pane_controls.dart' show textWidth;
import 'player_actions.dart' show ContextMenuKeys, contextMenu;
import 'theme.dart';
import 'workspace_pages.dart' show PairingControl;

/// What a section tab's menu asks the workspace to do.
enum SectionMenuAction {
  print,
  wallChart,
  preview,
  settings,
  sideGame,
  combine,
  help,
  delete,
}

/// The strip of section tabs under the top bar: All sections, then each
/// section with its progress, scrolling sideways with the wheel. What makes
/// and sets up sections comes after them, with the page's next step
/// ([action]) between the two.
///
/// A tab's actions open from the menu button on the chosen tab, from
/// Shift+F10 or the Menu key on a focused tab, and from a right-click.
class SectionTabs extends StatelessWidget {
  const SectionTabs({
    required this.event,
    required this.sectionId,
    required this.scroll,
    required this.tabKey,
    required this.onPick,
    required this.onMenu,
    required this.onNewSection,
    required this.onEditQuadPairings,
    required this.onPairSideGame,
    this.onSetUp,
    this.action,
    this.tabsFirst = false,
    super.key,
  });
  final Event event;

  /// The section shown; all sections when it is null or no longer exists.
  final String? sectionId;
  final ScrollController scroll;

  /// A lasting key for the tab of a section id (`all` for All sections), so
  /// the workspace can scroll the chosen tab into view.
  final GlobalKey Function(String id) tabKey;
  final ValueChanged<String?> onPick;

  /// A choice from a tab's menu. [context] is the tab's, for printing.
  final void Function(
    BuildContext context,
    SectionMenuAction action,
    String? id,
  )
  onMenu;
  final VoidCallback onNewSection, onEditQuadPairings;

  /// Opens the panel that pairs two players for a game outside the rounds.
  final VoidCallback onPairSideGame;

  /// Opens Set up: every section's format and rounds in one panel.
  final VoidCallback? onSetUp;

  /// The page's next step, such as Create pairings, on the page that has one.
  /// Its place is kept whatever it says, so no tab moves as it changes.
  final Widget? action;

  /// On Players: [action] shows only where every tab fits beside it and the
  /// named buttons, so it takes room nothing else would use and nothing moves
  /// as it comes and goes.
  final bool tabsFirst;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final width = box.maxWidth;
      // What is left for the sections' own tabs beside All sections.
      final room =
          width -
          2 * pageGutter -
          (_reservedWidth(context, 'All sections', _wholeEvent(event), null) +
              _tabChrome) -
          _gap;
      final action = this.action;
      if (action == null || tabsFirst) {
        final words = width / scale >= 1100;
        final slot = action == null
            ? 0.0
            : math.min(
                room -
                    2 * _gap -
                    _buttonsWidth(context, words) -
                    _tabbed.fold(0.0, (sum, s) => sum + _tabWidth(context, s)),
                640 * scale,
              );
        return _strip(context, [
          if (slot >= _leastStep * scale) ...[
            SizedBox(
              key: const ValueKey('page-action'),
              width: slot,
              child: Align(
                alignment: Alignment.centerRight,
                heightFactor: 1,
                child: action,
              ),
            ),
            const SizedBox(width: _gap),
          ],
          ..._buttons(context, words),
        ]);
      }
      // Whether any section is ever paired round by round: decided by what
      // the sections are, not by what the action says now. Quads keep a
      // fixed schedule, and all it can come to say for them is Finish &
      // export, with "All rounds played" before it where the tabs can spare
      // the room.
      final pairs = event.sections.any((s) => !hasFixedQuadSchedule(s));
      final menuWidth = _outlinedWidth(context, 'Sections');
      final tabs = room - menuWidth - _gap;
      // Tabs a little short of room take it from the step, whose words wrap.
      final spare =
          tabs -
          _tabbed.fold(
            0.0,
            (sum, s) =>
                sum +
                _reservedWidth(context, s.name, progress(event, s), s) +
                _tabChrome,
          );
      final step = (width * 0.36).clamp(500 * scale, 640 * scale);
      final slot = pairs
          ? spare < step && spare >= 440 * scale
                ? spare.floorToDouble()
                : step
          : tabs - 300 * scale >= _roomyTabs * scale
          ? 300 * scale
          : PairingControl.finishWidth(context) + _gap;
      // In a narrow window or at large text the step takes a line of its
      // own rather than the tabs' room.
      final ownLine = pairs && tabs - slot < 400 * scale;
      final beside = ownLine ? 0.0 : _gap + slot;
      final named = room - _buttonsWidth(context, true) - beside;
      final sections = named >= _roomyTabs * scale
          ? _buttons(context, true)
          : [_menu(context)];
      final place = [
        if (!ownLine)
          Container(
            key: const ValueKey('page-action'),
            width: slot,
            height: PairingControl.heightIn(context, slot),
            // Tabs cut short end at a line, not at nothing.
            decoration: pairs || event.sections.isEmpty
                ? null
                : BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
            child: Align(alignment: Alignment.centerRight, child: action),
          ),
      ];
      final strip = _strip(context, [
        // The step's place is often empty, so it lies before the buttons,
        // which keep the corner they have on Players.
        ...place,
        if (!ownLine) const SizedBox(width: _gap),
        ...sections,
      ]);
      if (!ownLine) return strip;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          strip,
          Padding(
            key: const ValueKey('page-action-line'),
            padding: const EdgeInsets.fromLTRB(pageGutter, 8, pageGutter, 0),
            child: ConstrainedBox(
              // As tall when there is nothing to press.
              constraints: BoxConstraints(
                minHeight: PairingControl.heightIn(
                  context,
                  width - 2 * pageGutter,
                ),
              ),
              child: Align(
                alignment: Alignment.centerRight,
                heightFactor: 1,
                child: action,
              ),
            ),
          ),
        ],
      );
    },
  );

  /// Between the tabs, the section buttons and the page's next step.
  static const _gap = 12.0;

  /// Room enough for the sections' tabs, at the normal text size, that what
  /// stands beside them may use its full words.
  static const _roomyTabs = 600.0;

  /// The least room, at the normal text size, the next step shows in on
  /// Players: its button with the section's name whole, beside a caution.
  static const _leastStep = 440.0;

  static const _tabPadding = 12.0, _tabChrome = 2 * _tabPadding;

  /// A tab's menu button stands beside its name, over the end of the line
  /// below, so it adds no width of its own to most tabs.
  static const _menuSize = 28.0, _menuInset = 4.0;

  /// The room an outlined button with an icon takes.
  static double _outlinedWidth(BuildContext context, String label) =>
      textWidth(context, label, buttonTextOf(14)).ceil() + 24 + 2 + 18 + 8;

  /// The sections with a tab. One combined into another has none, unless it
  /// was chosen from the Sections menu: then last, so no tab moves for it.
  List<Section> get _tabbed => [
    for (final s in event.sections)
      if (!movedOut(s)) s,
    for (final s in event.sections)
      if (movedOut(s) && s.id == sectionId) s,
  ];

  bool get _setsUp =>
      onSetUp != null && event.sections.any((s) => !s.sideGames);
  bool get _hasQuads => event.sections.any(hasFixedQuadSchedule);

  /// The room [_buttons] take, with their words or as icons.
  double _buttonsWidth(BuildContext context, bool words) {
    double beside(String name) =>
        8 + (words ? _outlinedWidth(context, name) : _iconButton);
    return _outlinedWidth(context, 'New section') +
        (_setsUp ? beside('Set up') : 0) +
        (_hasQuads ? beside('Edit quad pairings') : 0);
  }

  /// An icon button's width, which no text size changes.
  static const _iconButton = 40.0;

  /// The room the tab of [s] takes.
  double _tabWidth(BuildContext context, Section s) =>
      _reservedWidth(context, s.name, progress(event, s), s) + _tabChrome;

  /// Set up, New section and Edit quad pairings, side by side. Without
  /// [words] only New section keeps its name, so the tabs keep their room.
  List<Widget> _buttons(BuildContext context, bool words) {
    Widget button(String key, IconData icon, String name, VoidCallback? run) =>
        words
        ? OutlinedButton.icon(
            key: ValueKey(key),
            onPressed: run,
            icon: Icon(icon, size: 18),
            label: Text(name),
          )
        : IconButton(
            key: ValueKey(key),
            tooltip: name,
            onPressed: run,
            icon: Icon(icon, size: 18),
          );
    return [
      if (_setsUp) ...[
        button('set-up-sections', Icons.tune, 'Set up', onSetUp),
        const SizedBox(width: 8),
      ],
      OutlinedButton.icon(
        key: const ValueKey('new-section'),
        onPressed: onNewSection,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('New section'),
      ),
      if (_hasQuads) ...[
        const SizedBox(width: 8),
        button(
          'edit-quad-pairings',
          Icons.edit_outlined,
          'Edit quad pairings',
          onEditQuadPairings,
        ),
      ],
    ];
  }

  /// The same three behind one named button, where the page's next step
  /// needs the room: on Pairings they are seldom wanted.
  Widget _menu(BuildContext context) => MenuAnchor(
    builder: (context, menu, _) => OutlinedButton.icon(
      key: const ValueKey('sections-menu'),
      icon: const Icon(Icons.expand_more, size: 18),
      iconAlignment: IconAlignment.end,
      label: const Text('Sections'),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
    menuChildren: [
      // Every section, as some tabs can be scrolled out of sight.
      for (final s in event.sections)
        MenuItemButton(
          key: ValueKey('sections-menu-${s.id}'),
          onPressed: () => onPick(s.id),
          trailingIcon: Text(
            progress(event, s),
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          child: Text(s.name),
        ),
      if (event.sections.isNotEmpty) const Divider(height: 9),
      if (_setsUp)
        MenuItemButton(
          key: const ValueKey('set-up-sections'),
          leadingIcon: const Icon(Icons.tune, size: 18),
          onPressed: onSetUp,
          child: const Text('Set up'),
        ),
      MenuItemButton(
        key: const ValueKey('new-section'),
        leadingIcon: const Icon(Icons.add, size: 18),
        onPressed: onNewSection,
        child: const Text('New section'),
      ),
      MenuItemButton(
        key: const ValueKey('sections-side-game'),
        leadingIcon: const Icon(Icons.person_add_alt, size: 18),
        onPressed: onPairSideGame,
        child: const Text('Pair a side game…'),
      ),
      if (event.sections.where((s) => !movedOut(s)).length > 1)
        MenuItemButton(
          key: const ValueKey('combine-sections'),
          leadingIcon: const Icon(Icons.merge, size: 18),
          onPressed: () =>
              onMenu(context, SectionMenuAction.combine, sectionId),
          child: const Text('Combine sections…'),
        ),
      if (_hasQuads)
        MenuItemButton(
          key: const ValueKey('edit-quad-pairings'),
          leadingIcon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: onEditQuadPairings,
          child: const Text('Edit quad pairings'),
        ),
    ],
  );

  /// The tabs, then [after] at the right.
  Widget _strip(BuildContext context, List<Widget> after) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('section-tabs'),
      padding: const EdgeInsets.symmetric(horizontal: pageGutter),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          _sectionLink(colors, 'All sections', null, _wholeEvent(event)),
          Expanded(
            child: Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && scroll.hasClients) {
                  GestureBinding.instance.pointerSignalResolver.register(
                    event,
                    (_) {
                      scroll.jumpTo(
                        (scroll.offset +
                                event.scrollDelta.dy +
                                event.scrollDelta.dx)
                            .clamp(0, scroll.position.maxScrollExtent),
                      );
                    },
                  );
                }
              },
              child: Scrollbar(
                controller: scroll,
                thumbVisibility: true,
                // Along the bottom it covers the line under the chosen tab.
                scrollbarOrientation: ScrollbarOrientation.top,
                // The tabs scroll as Tab reaches them; in a group of their
                // own the buttons beside them still come after the last.
                child: FocusTraversalGroup(
                  child: SingleChildScrollView(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in _tabbed)
                          _sectionLink(
                            colors,
                            s.name,
                            s.id,
                            progress(event, s),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: _gap),
          ...after,
        ],
      ),
    );
  }

  /// The All sections tab's second line: players, then what is still to come
  /// in from the rounds being played.
  static String _wholeEvent(Event e) {
    if (e.sections.any((s) => hasFixedQuadSchedule(s) && s.rounds.isNotEmpty)) {
      return _resultsIn([
        for (final s in e.sections)
          if (!s.sideGames) ..._games(e, s),
      ]);
    }
    final latest = [
      for (final s in e.sections)
        if (!s.sideGames && s.rounds.isNotEmpty) s.rounds.last,
    ];
    if (latest.isEmpty) {
      return counted(e.players.length, 'player');
    }
    final missing = latest
        .expand((r) => r.games)
        .where((g) => !g.outcome.resolved)
        .length;
    return missing == 0
        ? 'All results in'
        : '$missing ${missing == 1 ? 'result' : 'results'} missing';
  }

  /// A section tab's second line: players, then the latest round's state,
  /// marked FIDE when FIDE rates the section.
  static String progress(Event e, Section s) =>
      s.fideRated ? 'FIDE · ${_progress(e, s)}' : _progress(e, s);

  /// A quad is typed in any order, so it counts its whole schedule.
  static String _progress(Event e, Section s) =>
      hasFixedQuadSchedule(s) && s.rounds.isNotEmpty
      ? _resultsIn(_games(e, s))
      : s.sideGames
      ? '${counted(s.players.length, 'player')} · Side games'
      // A ladder plays no rounds: its games come one at a time.
      : s.rounds.isEmpty || s.format == Format.ladder
      ? counted(s.players.length, 'player')
      : 'Round ${s.rounds.length} · ${s.rounds.last.complete ? 'Complete' : '${s.rounds.last.games.where((g) => !g.outcome.resolved).length} missing'}';

  /// The games of [s], a quad's rounds not saved yet among them, as the
  /// boards on Pairings list them. Worked out once per saved event.
  static List<Game> _games(Event e, Section s) =>
      (_scheduled[e] ??= {})[s.id] ??= [
        for (final r in projectQuad(e, s).rounds) ...r.games,
      ];
  static final _scheduled = Expando<Map<String, List<Game>>>('section games');

  static String _resultsIn(List<Game> games) {
    final done = games.where((g) => g.outcome.resolved).length;
    return done == games.length
        ? 'All results in'
        : '$done of ${games.length} in';
  }

  static const _widestName = 320.0;

  /// Half the height of a tab's name, which starts 8 down.
  static const _nameMiddle = 9.0;

  static TextStyle _subtitleStyle(ColorScheme? colors) => TextStyle(
    fontSize: 12,
    color: colors?.onSurfaceVariant,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// What a tab's words are drawn over: a button's, a little wider than the
  /// page's.
  static final _tabText = buttonTextOf(14);

  /// The widest a tab's text gets: [label] in bold (up to the cut) with the
  /// menu button beside it, and [subtitle] or any progress line [section] can
  /// show later.
  double _reservedWidth(
    BuildContext context,
    String label,
    String subtitle,
    Section? section,
  ) {
    final name =
        math.min(
          textWidth(
            context,
            label,
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          MediaQuery.textScalerOf(context).scale(_widestName),
        ) +
        // The menu button reaches into the padding at the end.
        _menuSize +
        _menuInset +
        2 -
        _tabPadding;
    final lines = [subtitle];
    if (section == null) {
      lines.addAll([
        '${event.players.length} players',
        'All results in',
        '${event.players.length ~/ 2} results missing',
      ]);
      // Quads count their whole schedule, up to hundreds of games.
      if (event.sections.any(hasFixedQuadSchedule)) lines.add('888 of 888 in');
    }
    if (section != null && !section.sideGames) {
      final last = math.max(section.plannedRounds, section.rounds.length);
      final boards = (section.players.length / 2).ceil();
      final fide = section.fideRated ? 'FIDE · ' : '';
      lines.addAll([
        '${fide}Round $last · $boards missing',
        '${fide}Round $last · Complete',
      ]);
    }
    final progress = lines
        .map((l) => textWidth(context, l, _tabText.merge(_subtitleStyle(null))))
        .fold(0.0, math.max);
    return math.max(name, progress);
  }

  Widget _sectionLink(
    ColorScheme colors,
    String label,
    String? id,
    String subtitle,
  ) {
    final active =
        sectionId == id ||
        (id == null && !event.sections.any((s) => s.id == sectionId));
    final section = event.sections.where((s) => s.id == id).firstOrNull;
    final tab = Builder(
      builder: (context) => Container(
        key: tabKey(id ?? 'all'),
        decoration: BoxDecoration(
          color: active ? colors.surface : null,
          border: Border(
            bottom: BorderSide(
              color: active ? colors.onSurface : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Stack(
          children: [
            // One node: the tab's name and whether it is the current tab,
            // not an unnamed "selected" wrapper around a separate button.
            MergeSemantics(
              child: Semantics(
                selected: active,
                child: TextButton(
                  key: ValueKey('section-chip-${id ?? 'all'}'),
                  onPressed: () => onPick(id),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.onSurface,
                    padding: const EdgeInsets.symmetric(
                      horizontal: _tabPadding,
                      vertical: 8,
                    ),
                    shape: const RoundedRectangleBorder(),
                  ),
                  // As wide as the widest the tab gets: its name in bold and
                  // its progress at any point of the event. Results going in
                  // and choosing a tab never slide the tabs after it.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: _reservedWidth(
                        context,
                        label,
                        subtitle,
                        section,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // A very long name is cut short, so the tab and its
                        // menu button always fit in the strip together.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.textScalerOf(
                              context,
                            ).scale(_widestName),
                          ),
                          child: Text(
                            label,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(subtitle, style: _subtitleStyle(colors)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Every tab keeps room for the menu button, so choosing a tab
            // never shifts the tabs after it. Level with the name.
            if (active)
              Positioned(
                top:
                    MediaQuery.textScalerOf(context).scale(_nameMiddle) +
                    8 -
                    _menuSize / 2,
                right: _menuInset,
                child: _menuButton(colors, label, id, section),
              ),
          ],
        ),
      ),
    );
    return Builder(
      // The same tab when others come and go beside it, as when sections are
      // combined and Undo brings one back.
      key: ValueKey('tab-${id ?? 'all'}'),
      builder: (context) => ContextMenuKeys(
        onMenu: (position) => _openMenu(context, position, id, section),
        child: GestureDetector(
          // Its menu is on the tab's own button and keys; as a semantics
          // tap the right-click did nothing and hid the tab's name.
          excludeFromSemantics: true,
          onSecondaryTapDown: (details) =>
              _openMenu(context, details.globalPosition, id, section),
          child: tab,
        ),
      ),
    );
  }

  /// The chosen tab's menu button: the same menu as a right-click, for the
  /// mouse, Tab and Enter, and a screen reader.
  Widget _menuButton(
    ColorScheme colors,
    String label,
    String? id,
    Section? section,
  ) => Builder(
    builder: (context) {
      void open() {
        final box = context.findRenderObject()! as RenderBox;
        _openMenu(
          context,
          box.localToGlobal(Offset(0, box.size.height)),
          id,
          section,
        );
      }

      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): open,
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): open,
        },
        child: Tooltip(
          message: 'Section actions',
          // The button names its section; the tooltip would say less.
          excludeFromSemantics: true,
          child: IconButton(
            key: ValueKey('section-menu-${id ?? 'all'}'),
            onPressed: open,
            icon: Icon(
              Icons.more_vert,
              size: 18,
              semanticLabel: '$label actions',
            ),
            color: colors.onSurfaceVariant,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(
              width: _menuSize,
              height: _menuSize,
            ),
            // Compact would make it smaller still.
            visualDensity: VisualDensity.standard,
          ),
        ),
      );
    },
  );

  /// Opens the tab's menu at [position] and passes the choice on.
  Future<void> _openMenu(
    BuildContext context,
    Offset position,
    String? id,
    Section? section,
  ) async {
    final action = await contextMenu<SectionMenuAction>(context, position, [
      const PopupMenuItem(
        value: SectionMenuAction.print,
        child: Text('Print player list'),
      ),
      const PopupMenuItem(
        value: SectionMenuAction.preview,
        child: Text('Preview player list…'),
      ),
      const PopupMenuItem(
        value: SectionMenuAction.wallChart,
        child: Text('Print wall chart'),
      ),
      if (section == null) ...[
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: SectionMenuAction.sideGame,
          child: Text('Pair a side game…'),
        ),
      ] else ...[
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: SectionMenuAction.settings,
          child: Text('Rename / section settings…'),
        ),
        if (section.sideGames)
          const PopupMenuItem(
            value: SectionMenuAction.sideGame,
            child: Text('Pair a side game…'),
          ),
        const PopupMenuItem(
          value: SectionMenuAction.combine,
          child: Text('Combine sections…'),
        ),
        const PopupMenuItem(
          value: SectionMenuAction.help,
          child: Text('How these pairings work'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: SectionMenuAction.delete,
          enabled: section.rounds.isEmpty,
          child: Text(
            section.rounds.isEmpty
                ? 'Delete section'
                : 'Paired, so it can\'t be deleted',
          ),
        ),
      ],
    ]);
    if (!context.mounted || action == null) return;
    onMenu(context, action, id);
  }
}
