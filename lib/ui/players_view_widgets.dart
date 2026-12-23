part of 'players_view.dart';

double _columnWidth(BuildContext context, double width) =>
    width * MediaQuery.textScalerOf(context).scale(14) / 14;

/// Names a team for the ticked players, beside the table.
class _TeamPanel extends StatelessWidget {
  const _TeamPanel({
    required this.controller,
    required this.ids,
    required this.onClose,
  });
  final TournamentController controller;
  final List<String> ids;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final e = c.event!;
    final teams = ids.map((id) => e.player(id).team).toSet();
    return FieldsPanel(
      key: ValueKey('team-${ids.join()}'),
      controller: c,
      draftKey: 'draft-team-${(ids.toList()..sort()).join(',')}',
      title: 'Team for ${ids.length} ${ids.length == 1 ? 'player' : 'players'}',
      description: 'Leave blank to remove the team.',
      fields: const [FieldSpec('team', 'Team')],
      values: {'team': teams.length == 1 ? teams.single : ''},
      onClose: onClose,
      savedNotice: 'Saved the team.',
      onSave: (v) => c.assignTeam(ids, v['team'] ?? ''),
    );
  }
}

/// An event without players: the ways to add them.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.onRefreshRoster,
    required this.onImport,
    required this.onPaste,
    required this.onAdd,
  });
  final VoidCallback? onRefreshRoster;
  final VoidCallback onImport, onPaste, onAdd;

  @override
  Widget build(BuildContext context) {
    final rows = [
      if (onRefreshRoster != null)
        _way(
          context,
          Icons.add_link,
          'Add from URL',
          "The entry list on your club's website",
          onRefreshRoster,
          key: const ValueKey('add-from-url'),
        ),
      _way(
        context,
        Icons.upload_file_outlined,
        'Import file…',
        'A CSV or text file saved from a spreadsheet',
        onImport,
      ),
      _way(
        context,
        Icons.content_paste,
        'Paste',
        'Rows copied from a spreadsheet or an email',
        onPaste,
      ),
      _way(
        context,
        Icons.add,
        'Add one player',
        'Name, US Chess ID and rating',
        onAdd,
      ),
    ];
    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        // Where Pairings says the same of an empty event.
        padding: const EdgeInsets.fromLTRB(pageGutter, 16, pageGutter, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: _columnWidth(context, 520)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Add your players',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 16),
              for (final row in rows) ...[const Divider(height: 1), row],
              const Divider(height: 1),
              const SizedBox(height: 16),
              Text(
                'Next: make a section, then Create pairings.',
                key: const ValueKey('welcome-next'),
                style: _muted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One way to add players: its button, and what it is for.
  Widget _way(
    BuildContext context,
    IconData icon,
    String label,
    String use,
    VoidCallback? onPressed, {
    Key? key,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      spacing: 16,
      children: [
        SizedBox(
          width: _columnWidth(context, 168),
          child: OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            // The icons line up under one another, and so do the labels.
            style: const ButtonStyle(alignment: Alignment.centerLeft),
            icon: Icon(icon, size: 18),
            label: Text(label),
          ),
        ),
        Expanded(child: Text(use, style: _muted(context))),
      ],
    ),
  );

  TextStyle _muted(BuildContext context) => TextStyle(
    fontSize: 13,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
}

/// Bulk actions for the ticked players, in the right-hand column so the
/// table never moves when a box is ticked.
class _SelectionPanel extends StatelessWidget {
  const _SelectionPanel({
    required this.event,
    required this.ids,
    required this.moveTo,
    required this.moveReason,
    required this.swapping,
    required this.canSwap,
    required this.onClear,
    required this.onConfirmMove,
    required this.onCancelMove,
    required this.onMoveTo,
    required this.onNewSection,
    required this.onSwap,
    required this.onAvoid,
    required this.onTeam,
    required this.onStatus,
  });
  final Event event;

  /// The ticked players, in the order they were ticked.
  final List<String> ids;

  /// A move waiting for a reason.
  final String? moveTo;
  final TextEditingController moveReason;

  /// Swapping waits for a second press to confirm.
  final bool swapping;

  /// Two ticked players who can exchange sections.
  final bool canSwap;
  final VoidCallback onClear, onConfirmMove, onCancelMove, onNewSection;
  final ValueChanged<String> onMoveTo;
  final VoidCallback onSwap, onAvoid, onTeam;
  final void Function(StatusAction action, List<String> ids) onStatus;

  @override
  Widget build(BuildContext context) {
    final e = event, colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final names = ids.map((id) => e.player(id).name).toList();
    final check = moveTo == null ? null : MoveCheck(e, ids, moveTo!);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
    return SidePanel(
      key: const ValueKey('selection-panel'),
      title: '${ids.length} ${ids.length == 1 ? 'player' : 'players'} selected',
      onClose: onClear,
      footer: [
        OutlinedButton(
          key: const ValueKey('clear-selection'),
          onPressed: onClear,
          child: const Text('Clear selection'),
        ),
      ],
      children: [
        // Two lines whatever is ticked, so ticking another player never
        // moves the section chips below while they are being aimed at.
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(14 * 1.4 * 2),
          child: Text(
            names.length <= 6
                ? names.join(', ')
                : '${names.take(5).join(', ')} and ${names.length - 5} more',
            style: muted.copyWith(fontSize: 14),
            strutStyle: const StrutStyle(
              fontSize: 14,
              height: 1.4,
              forceStrutHeight: true,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...[
          heading(e.sections.isEmpty ? 'Put in a section' : 'Move to section'),
          if (moveTo != null) ...[
            Text(
              'Move to ${e.sections.firstWhere((s) => s.id == moveTo).name}?',
            ),
            const SizedBox(height: 8),
            if (check!.problem ?? check.unpairNotice case final note?) ...[
              Text(
                note,
                key: ValueKey(
                  check.problem == null ? 'move-unpairs' : 'move-blocked',
                ),
                style: TextStyle(
                  fontSize: 13,
                  color: check.problem == null
                      ? attentionColor(colors)
                      : colors.error,
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (outsideRatingNote(
                  e,
                  ids,
                  e.sections.firstWhere((s) => s.id == moveTo),
                )
                case final note?) ...[
              Text(
                note,
                key: const ValueKey('move-range'),
                style: TextStyle(fontSize: 13, color: attentionColor(colors)),
              ),
              const SizedBox(height: 8),
            ],
            // Rounds have been played, so the move goes on record.
            if (check.needsReason) ...[
              TextField(
                key: const ValueKey('move-reason'),
                controller: moveReason,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Reason'),
                onSubmitted: (_) => onConfirmMove(),
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: check.problem == null ? onConfirmMove : null,
                  child: Text(
                    check.unstarted.isEmpty ? 'Move' : 'Unpair and move',
                  ),
                ),
                TextButton(
                  onPressed: onCancelMove,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ] else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in e.sections)
                  ActionChip(
                    chipAnimationStyle: noChipAnimation,
                    key: ValueKey('move-to-${s.id}'),
                    tooltip:
                        '${s.name} has ${s.players.length} '
                        '${s.players.length == 1 ? 'player' : 'players'}',
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Flexible(
                          child: Text(s.name, overflow: TextOverflow.ellipsis),
                        ),
                        Text(
                          '${s.players.length}',
                          style: muted.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    onPressed: ids.every(s.players.contains)
                        ? null
                        : () => onMoveTo(s.id),
                  ),
                ActionChip(
                  chipAnimationStyle: noChipAnimation,
                  key: const ValueKey('selection-new-section'),
                  avatar: Icon(Icons.add, size: 18, color: colors.onSurface),
                  label: const Text('New section…'),
                  onPressed: onNewSection,
                ),
              ],
            ),
        ],
        heading('Actions'),
        // One a line, with those for two players last, so ticking another
        // player moves none of the others.
        for (final button in <Widget>[
          OutlinedButton.icon(
            onPressed: onTeam,
            icon: const Icon(Icons.group_outlined, size: 18),
            label: const Text('Assign team'),
          ),
          for (final action in statusActions(e, ids))
            OutlinedButton(
              key: ValueKey('selection-${action.name}'),
              onPressed: () => onStatus(action, ids),
              child: Text(statusLabel(e, action, ids)),
            ),
          if (canSwap)
            OutlinedButton(
              onPressed: onSwap,
              child: Text(
                swapping
                    ? 'Confirm swap: ${e.player(ids.first).name} ↔ ${e.player(ids.last).name}'
                    : 'Swap sections',
              ),
            ),
          if (ids.length == 2)
            OutlinedButton(
              onPressed: onAvoid,
              child: const Text('Do not pair together'),
            ),
        ])
          Padding(padding: const EdgeInsets.only(bottom: 8), child: button),
      ],
    );
  }
}

/// Confirms a finished import or rating update in place, with Undo.
class _DonePanel extends StatelessWidget {
  const _DonePanel({
    required this.title,
    required this.message,
    required this.canUndo,
    required this.onUndo,
    required this.onClose,
  });
  final String title, message;

  /// Nothing has changed since, so Undo takes back exactly this.
  final bool canUndo;
  final VoidCallback onUndo, onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SidePanel(
      key: const ValueKey('done-panel'),
      title: title,
      onClose: onClose,
      footer: [
        Row(
          children: [
            if (canUndo)
              OutlinedButton.icon(
                key: const ValueKey('done-undo'),
                onPressed: onUndo,
                icon: const Icon(Icons.undo),
                label: const Text('Undo'),
              ),
            const Spacer(),
            OutlinedButton(
              key: const ValueKey('done-close'),
              autofocus: true,
              onPressed: onClose,
              child: const Text('Done'),
            ),
          ],
        ),
      ],
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 20,
                color: colors.onSurface,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(message)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          canUndo
              ? 'Undo puts everything back as it was.'
              : 'Later changes were made. Undo is in History.',
          style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// The players page above the table: search, adding players, ratings and
/// the other player tools, then the count.
class _RosterPage extends StatelessWidget {
  const _RosterPage({
    required this.controller,
    required this.search,
    required this.onSearchChanged,
    required this.onSearchSubmitted,
    required this.tools,
    required this.onAdd,
    required this.fideOnly,
    required this.onRefreshRatings,
    required this.refreshable,
    required this.title,
    required this.table,
  });
  final TournamentController controller;
  final TextEditingController search;
  final VoidCallback onSearchChanged, onSearchSubmitted;
  final Widget tools;
  final VoidCallback onAdd;

  /// A FIDE-only view refreshes from FIDE's list.
  final bool fideOnly;
  final VoidCallback? onRefreshRatings;

  /// The workspace can refresh ratings from US Chess.
  final bool refreshable;
  final String title;
  final Widget table;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, layout) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight:
                layout.maxHeight *
                (MediaQuery.textScalerOf(context).scale(14) > 21 ? 0.3 : 0.4),
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(pageGutter, 12, pageGutter, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final searchBox = SearchField(
                        key: const ValueKey('player-search'),
                        controller: search,
                        width: math.min(
                          220,
                          constraints.maxWidth /
                              MediaQuery.textScalerOf(context).scale(1),
                        ),
                        onChanged: onSearchChanged,
                        onSubmitted: onSearchSubmitted,
                      );
                      final actions = Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: onAdd,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add player'),
                          ),
                          if (fideOnly)
                            OutlinedButton(
                              key: const ValueKey('refresh-fide'),
                              onPressed: () =>
                                  showFideList(context, controller),
                              child: const Text('Update FIDE ratings'),
                            )
                          else if (refreshable)
                            OutlinedButton(
                              key: const ValueKey('refresh-uscf'),
                              onPressed: onRefreshRatings,
                              child: const Text('Refresh from US Chess'),
                            ),
                          tools,
                        ],
                      );
                      return Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [searchBox, actions],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final standingsPane = Column(
                key: const ValueKey('standings-pane'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      pageGutter,
                      4,
                      pageGutter,
                      8,
                    ),
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Flexible(child: table),
                ],
              );
              return standingsPane;
            },
          ),
        ),
      ],
    ),
  );
}

/// The Player tools menu: other ways to add players, FIDE ratings, printing
/// the list, and the optional columns.
class _PlayerTools extends StatelessWidget {
  const _PlayerTools({
    required this.controller,
    required this.onRefreshRoster,
    required this.onNotes,
    required this.onImport,
    required this.onPaste,
    required this.onPrint,
    required this.showRatingPreview,
    required this.onShowRatingPreview,
    required this.showIds,
    required this.onShowIds,
  });
  final TournamentController controller;
  final VoidCallback? onRefreshRoster, onNotes;
  final VoidCallback onImport, onPaste;

  /// Null when there is no section to print.
  final VoidCallback? onPrint;
  final bool showRatingPreview, showIds;
  final ValueChanged<bool?> onShowRatingPreview, onShowIds;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    builder: (context, menu, child) => OutlinedButton.icon(
      key: const ValueKey('player-tools'),
      icon: const Icon(Icons.expand_more, size: 18),
      iconAlignment: IconAlignment.end,
      label: const Text('Player tools'),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
    menuChildren: [
      if (onRefreshRoster != null)
        MenuItemButton(
          key: const ValueKey('update-event'),
          leadingIcon: const Icon(Icons.sync, size: 18),
          onPressed: onRefreshRoster,
          child: const Text('Refresh from URL'),
        ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.upload_file_outlined, size: 18),
        onPressed: onImport,
        child: const Text('Import file…'),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.content_paste, size: 18),
        onPressed: onPaste,
        child: const Text('Paste'),
      ),
      if (onNotes != null &&
          controller.event!.players.any(
            (p) => p.registrationNote.trim().isNotEmpty,
          ))
        MenuItemButton(
          key: const ValueKey('registration-notes-menu'),
          leadingIcon: const Icon(Icons.sticky_note_2_outlined, size: 18),
          onPressed: onNotes,
          child: Text(switch (controller.event!.players
              .where((p) => p.noteWaiting && !p.withdrawn)
              .length) {
            0 => 'Registration notes',
            final n => 'Registration notes ($n)',
          }),
        ),
      if (hasFideSection(controller.event!))
        MenuItemButton(
          key: const ValueKey('fide-ratings'),
          leadingIcon: const Icon(Icons.public, size: 18),
          onPressed: () => showFideList(context, controller),
          child: const Text('FIDE ratings…'),
        ),
      if (onPrint != null)
        MenuItemButton(
          key: const ValueKey('print-standings'),
          leadingIcon: const Icon(Icons.print_outlined, size: 18),
          onPressed: onPrint,
          child: const Text('Print player list'),
        ),
      const Divider(),
      CheckboxMenuButton(
        key: const ValueKey('show-rating-preview'),
        value: showRatingPreview,
        onChanged: onShowRatingPreview,
        child: const Text('Show rating estimates'),
      ),
      CheckboxMenuButton(
        value: showIds,
        onChanged: onShowIds,
        child: const Text('Show US Chess IDs'),
      ),
    ],
  );
}

/// The crosstable's title, with a Scheveningen's match score beside it and,
/// where there is no room for every round, which ones show and the way to the
/// others.
class _CrosstableHeading extends StatelessWidget {
  const _CrosstableHeading({
    required this.matchScore,
    required this.columns,
    required this.narrow,
    required this.room,
    required this.onPage,
  });
  final String? matchScore;
  final ShownColumns columns;
  final bool narrow;

  /// The table's width before text scaling; set wherever columns are left out.
  final double? room;

  /// Shows the columns from this one on.
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      fontSize: 13,
      height: 1.2,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    const title = Text(
      'Crosstable',
      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.2),
    );
    final score = matchScore == null
        ? null
        : Text(key: const ValueKey('match-score'), matchScore!, style: muted);
    final showing = columns.windowText;
    Widget page(String key, IconData icon, String tooltip, int? from) =>
        IconButton(
          key: ValueKey(key),
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          tooltip: tooltip,
          onPressed: from == null ? null : () => onPage(from),
          icon: Icon(icon, size: 20),
        );
    final pages = [
      if (showing != null) ...[
        page(
          'rounds-earlier',
          Icons.chevron_left,
          'Show earlier rounds',
          columns.earlier ? columns.earlierFrom(room!) : null,
        ),
        page(
          'rounds-later',
          Icons.chevron_right,
          columns.window!.$2 >= columns.rounds - 1 &&
                  columns.tiebreaks.isNotEmpty
              ? 'Show the tie-breaks'
              : 'Show later rounds',
          columns.later ? columns.laterFrom : null,
        ),
      ],
    ];
    if (!narrow) {
      return PaneHeading(
        child: Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            title,
            ?score,
            if (showing != null) ...[
              // Before the words, so paging never moves the buttons.
              Row(mainAxisSize: MainAxisSize.min, children: pages),
              Text(showing, key: const ValueKey('rounds-shown'), style: muted),
            ],
          ],
        ),
      );
    }
    // Two lines in the height of one control, as the round's heading beside
    // it, so the titles share a line and nothing moves as rounds are added.
    return PaneHeading(
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    title,
                    if (score != null) Flexible(child: score),
                  ],
                ),
                Text(
                  showing ??
                      switch (columns.rounds) {
                        0 => '',
                        1 => '1 round',
                        final n => 'All $n rounds',
                      },
                  key: const ValueKey('rounds-shown'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
          ...pages,
        ],
      ),
    );
  }
}

/// Find a player, choose the order of the rows, print, switch to prize
/// standings, and the tie-break order; a key that is not a result says
/// which keys are.
class _CrosstableToolbar extends StatelessWidget {
  const _CrosstableToolbar({
    required this.search,
    required this.onSearchChanged,
    required this.onSearchSubmitted,
    required this.onPrint,
    required this.ranked,
    required this.prizeSection,
    required this.prizeStandings,
    required this.onPrizeStandings,
    required this.order,
    required this.onOrder,
    required this.tiebreakColumns,
    required this.invalidKey,
    required this.room,
  });

  /// The table's width before text scaling where the tools must fit it in
  /// one row: the search box gives way. Null where there is room to spare.
  final double? room;
  final TextEditingController search;
  final VoidCallback onSearchChanged, onSearchSubmitted;

  /// The order the rows are listed in; null where there are no rows to
  /// order.
  final CrosstableOrder? order;
  final ValueChanged<CrosstableOrder> onOrder;

  /// Null when there is no section to print.
  final VoidCallback? onPrint;
  final bool ranked, prizeSection, prizeStandings;
  final ValueChanged<bool> onPrizeStandings;
  final List<TiebreakMethod> tiebreakColumns;
  final bool invalidKey;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // A key that is not a result is answered under the toolbar, over the
    // table, so the table does not drop and come back up.
    return FloatingHint(
      inset: 12,
      hint: invalidKey
          ? Semantics(
              liveRegion: true,
              child: Text(
                key: const ValueKey('standing-key-hint'),
                wrongKeyHint,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(pageGutter, 0, pageGutter, 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SearchField(
              key: const ValueKey('player-search'),
              controller: search,
              width: switch (room) {
                null => 200,
                final room => (room - 204 - 36 - 16).clamp(100, 200),
              },
              onChanged: onSearchChanged,
              onSubmitted: onSearchSubmitted,
            ),
            if (order case final order?)
              // The weight of the buttons beside it.
              DefaultTextStyle.merge(
                style: const TextStyle(fontWeight: FontWeight.w500),
                child: Theme(
                  data: Theme.of(context).copyWith(
                    // At large text its padding gives way, as the buttons' does.
                    inputDecorationTheme: Theme.of(context).inputDecorationTheme
                        .copyWith(
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical:
                                (toolbarHeight(context) -
                                    MediaQuery.textScalerOf(
                                      context,
                                    ).scale(20)) /
                                2,
                          ),
                        ),
                  ),
                  child: PlainSelect<CrosstableOrder>(
                    key: const ValueKey('crosstable-order'),
                    // Wide enough for the longest choice, so picking one never
                    // moves the controls beside it.
                    width: MediaQuery.textScalerOf(context).scale(204),
                    semanticLabel: 'Crosstable order',
                    value: order,
                    options: [
                      for (final o in CrosstableOrder.values)
                        SelectOption(o, o.label),
                    ],
                    onChanged: onOrder,
                  ),
                ),
              ),
            if (onPrint != null)
              IconButton(
                key: const ValueKey('print-standings'),
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                tooltip: ranked ? 'Print standings' : 'Print player list',
                onPressed: onPrint,
                icon: const Icon(Icons.print_outlined, size: 18),
              ),
            if (prizeSection)
              ToolbarChips(
                child: FilterChip(
                  key: const ValueKey('prize-standings'),
                  chipAnimationStyle: noChipAnimation,
                  label: const Text('Prize standings'),
                  selected: prizeStandings,
                  onSelected: onPrizeStandings,
                ),
              ),
            if (tiebreakColumns.isNotEmpty)
              Text(
                key: const ValueKey('standings-tiebreak-order'),
                'Tie-breaks: ${tiebreakColumns.map((m) => m.label).join(', ')}',
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

/// The rows on a ruled sheet under their column header, scrolling inside
/// the pane when it has a height to fill.
class _RosterTable extends StatelessWidget {
  const _RosterTable({
    required this.items,
    required this.width,
    required this.scroll,
    required this.standingsOnly,
    required this.searched,
    required this.columns,
    this.elsewhere,
  });
  final List<Widget> items;

  /// The table's width before text scaling.
  final double width;
  final ScrollController scroll;
  final bool standingsOnly;

  /// Something is typed in the search box.
  final bool searched;
  final Widget columns;

  /// What the search does find in the sections not on screen.
  final Widget? elsewhere;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (items.isEmpty) {
      // Only a search can come up empty; with nothing typed there is simply
      // nobody to list yet.
      return searched
          ? EmptyState(
              icon: Icons.search_off,
              title: elsewhere == null ? 'No matches' : 'Not in this section',
              body: elsewhere == null
                  ? 'Try a different name or US Chess ID.'
                  : 'Click a name to go there.',
              action: elsewhere,
            )
          : Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  pageGutter,
                  8,
                  pageGutter,
                  16,
                ),
                child: Text(
                  'No players yet.',
                  key: const ValueKey('no-players'),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            );
    }
    return Padding(
      padding: standingsOnly
          ? const EdgeInsets.fromLTRB(pageGutter, 4, pageGutter, 12)
          : const EdgeInsets.fromLTRB(pageGutter, 0, pageGutter, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final minimum = width * scale;
          // As wide as the boards pane beside it grows (its sheet, less padding).
          final available = constraints.maxWidth.clamp(0.0, 736 * scale);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              // Match the boards in Pairings; keep the roster compact, its
              // names giving way before a column is cut off at the edge.
              width: standingsOnly
                  ? math.max(available, minimum)
                  : constraints.maxWidth.clamp(
                      minimum -
                          (RosterColumns.name - RosterColumns.leastName) *
                              scale,
                      minimum,
                    ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: !constraints.hasBoundedHeight
                    ? StickyTable(head: columns, rows: items)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          columns,
                          Flexible(
                            child: ListView(
                              shrinkWrap: true,
                              controller: scroll,
                              children: items,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The column headings, matching the cells each row shows.
class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({
    required this.columns,
    required this.draft,
    this.tickAll,
    this.choices = const [],
    this.onChooseAll,
  });
  final ShownColumns columns;

  /// The box that ticks everyone listed, where one section is shown and has
  /// no heading of its own.
  final Widget? tickAll;

  /// The open rating review, whose columns show when [columns] has them.
  final RatingRefresh? draft;

  /// The rating choices still open among the players listed, which the
  /// heading's tick box switches together.
  final List<RatingChoice> choices;
  final ValueChanged<bool>? onChooseAll;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget cell(double width, String text, {bool center = false}) => SizedBox(
      width: _columnWidth(context, width),
      child: Text(
        text,
        textAlign: center ? TextAlign.center : null,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return Container(
      key: const ValueKey('player-column-header'),
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colors.onSurfaceVariant,
        ),
        child: Row(
          children: [
            if (columns.checkbox)
              SizedBox(
                width: _columnWidth(context, RosterColumns.check),
                child: tickAll == null
                    ? null
                    : Align(
                        alignment: Alignment.centerLeft,
                        heightFactor: 1,
                        child: _HeadingBox(tickAll!),
                      ),
              ),
            // Once play starts Rank is the place, whatever order the rows
            // are listed in; # stays the pairing number.
            if (columns.scores && columns.rank)
              cell(RosterColumns.rank, 'Rank'),
            cell(RosterColumns.number, '#'),
            const Expanded(child: Text('Name')),
            if (columns.ids) cell(RosterColumns.id, 'US Chess ID'),
            if (columns.rating)
              cell(
                RosterColumns.rating,
                draft == null && !columns.choice ? 'Rating' : 'Entered',
              ),
            if (columns.fide) ...[
              cell(RosterColumns.id, 'FIDE ID'),
              cell(RosterColumns.rating, 'FIDE'),
            ],
            if (draft case final draft? when columns.review) ...[
              cell(RosterColumns.proposal, proposedHeading(draft)),
              cell(RosterColumns.uscfName, 'US Chess name'),
            ],
            if (columns.choice)
              _RatingChoiceHeading(choices: choices, onChooseAll: onChooseAll),
            if (columns.ratingPreview)
              cell(RosterColumns.preview, 'Est. regular (Δ)'),
            if (columns.membership)
              cell(RosterColumns.membership, 'US Chess expires'),
            if (columns.note) cell(RosterColumns.note, 'Registration note'),
            for (final r in columns.shownRounds)
              cell(columns.roundWidth, 'R$r', center: true),
            if (columns.scores) cell(RosterColumns.points, 'Pts', center: true),
            for (final m in columns.shownTiebreaks)
              Tooltip(
                message: '${m.label} (${m.rule})',
                child: cell(RosterColumns.tiebreak, m.short, center: true),
              ),
          ],
        ),
      ),
    );
  }
}

/// A full-size tick box that leaves the column heads their height.
class _HeadingBox extends StatelessWidget {
  const _HeadingBox(this.box);
  final Widget box;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 24,
    height: 16,
    child: OverflowBox(minHeight: 24, maxHeight: 24, child: box),
  );
}

/// The box that ticks every one of [players], or unticks them when all are.
class _TickAll extends StatelessWidget {
  const _TickAll({
    required this.label,
    required this.players,
    required this.picked,
    required this.onTick,
  });
  final String label;
  final List<Player> players;

  /// How many of [players] are ticked.
  final int picked;
  final void Function(Iterable<String> ids, bool value) onTick;

  static String labelFor(Section? s) =>
      'Select all visible players in ${s?.name ?? 'unassigned players'}';

  @override
  Widget build(BuildContext context) => PlainCheckbox(
    label: label,
    tristate: true,
    value: picked == 0
        ? false
        : picked == players.length
        ? true
        : null,
    onChanged: players.isEmpty
        ? null
        : (_) => onTick(players.map((p) => p.id), picked != players.length),
  );
}

/// A section's name over its players, with a box that ticks them all.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.section,
    required this.players,
    required this.picked,
    required this.checkbox,
    required this.standingsOnly,
    required this.onTick,
  });

  /// Null for the players not in a section.
  final Section? section;
  final List<Player> players;

  /// How many of [players] are ticked.
  final int picked;
  final bool checkbox, standingsOnly;
  final void Function(Iterable<String> ids, bool value) onTick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final s = section;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.outlineVariant),
          bottom: BorderSide(color: colors.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          if (checkbox)
            SizedBox(
              width: _columnWidth(context, RosterColumns.check),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _TickAll(
                  label: _TickAll.labelFor(s),
                  players: players,
                  picked: picked,
                  onTick: onTick,
                ),
              ),
            ),
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: s?.name ?? 'Not in a section',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (!standingsOnly)
                    TextSpan(
                      text:
                          '   ${[counted(s?.players.length ?? players.length, 'player'), if (standingsOnly && s != null) pairingFormat(s) == s.format ? formatName(s.format) : 'Quad · will pair as a small Swiss', if (standingsOnly && s != null) boardRange(s), if (standingsOnly && s != null && s.rounds.isNotEmpty) 'round ${s.rounds.length} of ${s.plannedRounds}'].join(' · ')}',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// The bar over a section's entrants outside its rating range, who are
/// listed last until the section is paired. It says the rule in words, so
/// the marks on the rows below need none, and its box ticks them all.
class _OutsideRangeBar extends StatelessWidget {
  const _OutsideRangeBar({
    required this.event,
    required this.section,
    required this.players,
    required this.picked,
    required this.checkbox,
    required this.onTick,
    super.key,
  });
  final Event event;
  final Section section;

  /// The listed players outside the range.
  final List<Player> players;

  /// How many of [players] are ticked.
  final int picked;
  final bool checkbox;
  final void Function(Iterable<String> ids, bool value) onTick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: colors.outline),
          bottom: BorderSide(color: colors.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          if (checkbox)
            SizedBox(
              width: _columnWidth(context, RosterColumns.check),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _TickAll(
                  label:
                      'Select the players outside the rating range of '
                      '${section.name}',
                  players: players,
                  picked: picked,
                  onTick: onTick,
                ),
              ),
            ),
          Icon(Icons.error_outline, size: 16, color: attentionColor(colors)),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: const TextStyle(fontSize: 13),
                children: [
                  TextSpan(
                    text: 'Outside the rating range (${players.length})',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: '   ${eligibilityRule(event, section)}',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A mark at the right edge of a cell for something worth a second look:
/// an icon alone, so it never crowds or truncates the cell. Its [reason]
/// shows at once on hover and is read by screen readers; the same reason
/// is in words in the player's card and beside the table.
class _AttentionMark extends StatefulWidget {
  const _AttentionMark({required this.reason, super.key});
  final String reason;

  @override
  State<_AttentionMark> createState() => _AttentionMarkState();
}

class _AttentionMarkState extends State<_AttentionMark> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final attention = attentionColor(Theme.of(context).colorScheme);
    return Tooltip(
      message: widget.reason,
      waitDuration: Duration.zero,
      child: MouseRegion(
        onEnter: (_) => setState(() => hovered = true),
        onExit: (_) => setState(() => hovered = false),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: hovered ? attention.withValues(alpha: 0.16) : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Icon(Icons.error_outline, size: 16, color: attention),
        ),
      ),
    );
  }
}

/// A section with nobody listed in it.
class _EmptyGroup extends StatelessWidget {
  const _EmptyGroup({
    required this.standingsOnly,
    required this.alone,
    required this.movedOut,
  });
  final bool standingsOnly;

  /// It is the one section shown, so there is nobody below to move here.
  final bool alone;

  /// They were here and have moved on, as when sections are combined.
  final bool movedOut;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageGutter, 12, pageGutter, 12),
    child: Text(
      movedOut
          ? 'Its players are in another section now.'
          : standingsOnly
          ? 'No players yet.'
          : alone
          ? 'No players. Tick players in All sections and move them here.'
          : 'No players. Tick players below and move them here.',
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Every player's place, by id. One result moves many places at once, so each
/// row's cell reads its own here and the row around it is not redrawn.
class _Ranks extends InheritedModel<String> {
  const _Ranks({required this.places, required super.child});
  final Map<String, String> places;

  static String of(BuildContext context, String id) =>
      InheritedModel.inheritFrom<_Ranks>(context, aspect: id)?.places[id] ?? '';

  @override
  bool updateShouldNotify(_Ranks old) => !mapEquals(places, old.places);

  @override
  bool updateShouldNotifyDependent(_Ranks old, Set<String> ids) =>
      ids.any((id) => places[id] != old.places[id]);
}

class _RankCell extends StatelessWidget {
  const _RankCell(this.id);
  final String id;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _columnWidth(context, RosterColumns.rank),
    child: Text(
      _Ranks.of(context, id),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// One player's row: tick box, place, number, name and the columns the
/// table shows.
class _PlayerRow extends StatelessWidget {
  const _PlayerRow({
    super.key,
    required this.event,
    required this.player,
    required this.section,
    required this.number,
    required this.standing,
    required this.ticked,
    required this.open,
    required this.standingsOnly,
    required this.columns,
    required this.draft,
    required this.choice,
    required this.onChoose,
    required this.roundCells,
    required this.onMenu,
    required this.onRemove,
    required this.onOpen,
    required this.onTick,
  });

  /// The event players and FIDE categories are looked up in.
  final Event event;
  final Player player;
  final Section? section;
  final String number;
  final Standing? standing;
  final bool ticked;

  /// The player's card is open.
  final bool open;
  final bool standingsOnly;

  /// The columns shown, the same for the header and every row.
  final ShownColumns columns;

  /// The open rating review, whose columns show when [columns] has them.
  final RatingRefresh? draft;

  /// The entered and US Chess supplement ratings, when the player has both.
  final RatingChoice? choice;

  /// Switches to the supplement rating (true) or the entered one; null once
  /// the player's section is paired.
  final ValueChanged<bool>? onChoose;
  final List<Widget> roundCells;
  final ValueChanged<Offset> onMenu;
  final VoidCallback onRemove, onOpen;
  final ValueChanged<bool> onTick;

  @override
  Widget build(BuildContext context) {
    final p = player, s = section;
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    Widget cell(double width, String text, [TextStyle? style]) => SizedBox(
      width: _columnWidth(context, width),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    // Why the player is outside the section's rating range, marked at the
    // end of the name cell.
    final rangeProblem = standingsOnly || s == null
        ? null
        : eligibilityProblem(event, p, s);

    return ContextMenuKeys(
      onMenu: onMenu,
      child: CallbackShortcuts(
        bindings: {
          if (!standingsOnly) ...{
            const SingleActivator(LogicalKeyboardKey.delete): onRemove,
            // The Mac Delete key sends Backspace.
            const SingleActivator(LogicalKeyboardKey.backspace): onRemove,
          },
        },
        child: InkWell(
          key: ValueKey('player-${p.id}'),
          // The crosstable is one Tab stop, at a score cell; Space there
          // opens the player, and the search box finds anyone by name.
          canRequestFocus: !standingsOnly,
          onSecondaryTapDown: (details) => onMenu(details.globalPosition),
          onTap: onOpen,
          child: Container(
            constraints: standingsOnly
                ? const BoxConstraints(minHeight: 32)
                : null,
            // The crosstable's score boxes are two lines tall; closer
            // edges keep its rows the height they are without games.
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: standingsOnly ? 1.5 : 4,
            ),
            decoration: BoxDecoration(
              color: open || ticked ? colors.surfaceContainerHigh : null,
              border: Border(
                bottom: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            // The open player's row is ruled above and below, over its place.
            foregroundDecoration: open
                ? BoxDecoration(
                    border: Border.symmetric(
                      horizontal: BorderSide(color: colors.outline),
                    ),
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (columns.checkbox)
                      SizedBox(
                        width: _columnWidth(context, RosterColumns.check),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PlainCheckbox(
                            label: 'Select ${p.name}',
                            value: ticked,
                            onChanged: (v) => onTick(v == true),
                          ),
                        ),
                      ),
                    if (columns.scores && columns.rank)
                      KeyedSubtree(
                        key: ValueKey('rank-${p.id}'),
                        child: _RankCell(p.id),
                      ),
                    KeyedSubtree(
                      key: ValueKey('number-${p.id}'),
                      child: cell(RosterColumns.number, number, muted),
                    ),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: p.name,
                              semanticsLabel: p.withdrawn && standingsOnly
                                  ? '${p.name}, withdrawn'
                                  : null,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: standingsOnly
                                    ? FontWeight.w500
                                    : FontWeight.w600,
                                color: p.withdrawn
                                    ? colors.onSurfaceVariant
                                    : null,
                                decoration: p.withdrawn
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            if (p.team.isNotEmpty)
                              TextSpan(
                                text: '  · ${p.team}',
                                style: muted.copyWith(fontSize: 12),
                              ),
                            // The crosstable has room only for the line
                            // through the name.
                            if (p.withdrawn && !standingsOnly)
                              TextSpan(
                                text: '  withdrawn',
                                style: muted.copyWith(fontSize: 12),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Outside the name, so a long name never hides it.
                    if (rangeProblem != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 8),
                        child: _AttentionMark(
                          key: ValueKey('range-mark-${p.id}'),
                          reason:
                              '$rangeProblem Open the player to move them '
                              'or allow them in.',
                        ),
                      ),
                    if (columns.ids)
                      cell(
                        RosterColumns.id,
                        p.memberId.isEmpty ? '—' : p.memberId,
                        muted.copyWith(fontFamily: 'SourceCodePro'),
                      ),
                    if (columns.rating)
                      // Beside the US Chess column this is the entered
                      // rating, muted while the supplement is in use.
                      cell(
                        RosterColumns.rating,
                        ratingText(
                          columns.choice
                              ? choice?.entered ?? p.rating
                              : p.rating,
                        ),
                        TextStyle(
                          fontFamily: 'SourceCodePro',
                          color:
                              columns.choice && choice?.usingSupplement == true
                              ? colors.onSurfaceVariant
                              : null,
                        ),
                      ),
                    if (columns.fide) ...[
                      cell(
                        RosterColumns.id,
                        p.fideId.isEmpty ? '—' : p.fideId,
                        muted.copyWith(fontFamily: 'SourceCodePro'),
                      ),
                      () {
                        // The rating the player's section uses.
                        final rating = fideRating(
                          p,
                          s == null ? null : sectionFideCategory(event, s),
                        );
                        return cell(
                          RosterColumns.rating,
                          rating == 0 ? 'UNR' : '$rating',
                          const TextStyle(fontFamily: 'SourceCodePro'),
                        );
                      }(),
                    ],
                    if (draft case final draft? when columns.review) ...[
                      _ProposedRating(player: p, draft: draft),
                      _UscfName(player: p, draft: draft),
                    ],
                    if (columns.choice)
                      _RatingChoiceCell(
                        player: p,
                        choice: choice,
                        onChoose: onChoose,
                      ),
                    if (columns.ratingPreview)
                      _RatingPreview(event: event, player: p, section: s),
                    if (columns.membership)
                      SizedBox(
                        width: _columnWidth(context, RosterColumns.membership),
                        child: MembershipCell(
                          player: p,
                          eventDate: event.lastDate,
                        ),
                      ),
                    if (columns.note)
                      Tooltip(
                        message: p.registrationNote,
                        child: cell(
                          RosterColumns.note,
                          p.registrationNote.isEmpty ? '—' : p.registrationNote,
                          muted,
                        ),
                      ),
                    ...roundCells,
                    if (columns.scores) ...[
                      SizedBox(
                        width: _columnWidth(context, RosterColumns.points),
                        child: Text(
                          standing == null ? '' : halves(standing!.points),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      for (final m in columns.shownTiebreaks)
                        cell(
                          RosterColumns.tiebreak,
                          standing?.tiebreak(m)?.text ?? '',
                          muted,
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A round's cell in a player's row: their score boxes, or a mark with a
/// tooltip (a bye, or not paired yet), or nothing past the planned rounds.
class _RoundCell extends StatelessWidget {
  const _RoundCell({
    required this.width,
    required this.boxKey,
    required this.mark,
    required this.tip,
    required this.boxes,
  });

  /// Past the section's planned rounds: an empty column.
  const _RoundCell.blank({required this.width})
    : boxKey = null,
      mark = null,
      tip = '',
      boxes = const [];

  /// The column's width, before text scaling.
  final double width;

  /// Kept on the cell itself, where tests and the fuzzer find it.
  final Key? boxKey;

  /// Null for a blank cell.
  final String? mark;
  final String tip;
  final List<Widget> boxes;

  @override
  Widget build(BuildContext context) {
    final mark = this.mark;
    if (mark == null) {
      return SizedBox(width: _columnWidth(context, width));
    }
    return SizedBox(
      key: boxKey,
      width: _columnWidth(context, width),
      child: boxes.isEmpty
          ? Tooltip(
              message: tip,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                // On one line however narrow the column: a bye's mark is four
                // characters.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    mark,
                    softWrap: false,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          : Row(children: [for (final box in boxes) Expanded(child: box)]),
    );
  }
}

/// One game's score box in the crosstable, which takes result keys.
class _CellBox extends StatelessWidget {
  const _CellBox({
    required this.game,
    required this.caption,
    required this.half,
    required this.player,
    required this.round,
    required this.node,
    required this.focused,
    required this.entry,
    required this.label,
    required this.tip,
    required this.onKey,
    required this.onFocusChange,
    required this.onTap,
  });
  final Game game;

  /// Whom the player met and with which color ([seatCaption]).
  final String caption;

  /// One of two or more games side by side in the round's column.
  final bool half;
  final Player player;
  final int round;
  final FocusNode node;
  final bool focused;

  /// The one cell Tab enters the crosstable at.
  final bool entry;
  final String label, tip;
  final KeyEventResult Function(KeyEvent event) onKey;
  final ValueChanged<bool> onFocusChange;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final g = game, p = player;
    final mark = scoreMark(g.outcome, white: scoresAsWhite(g, p.id));
    node.skipTraversal = !entry;
    return Focus(
      focusNode: node,
      onKeyEvent: (_, event) => onKey(event),
      // Also called when only the traversal order changed.
      onFocusChange: (has) {
        if (has != focused) onFocusChange(has);
      },
      child: KeepWhileFocused(
        node: node,
        child: Semantics(
          label: label,
          child: Tooltip(
            message: tip,
            child: GestureDetector(
              key: ValueKey('standing-score-${g.id}-${p.id}'),
              onTap: onTap,
              child: Container(
                margin: EdgeInsets.symmetric(horizontal: half ? 1 : 2),
                // The ring is a pixel thicker and takes it from the padding.
                padding: EdgeInsets.symmetric(
                  vertical: focused ? 0 : 1,
                  horizontal: focused || half ? 0 : 1,
                ),
                decoration: scoreBoxLook(
                  colors,
                  waiting: !g.outcome.resolved,
                  focused: focused,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      mark.isEmpty ? '—' : mark,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // A number past 99 is all that has to shrink.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        caption,
                        key: ValueKey('cell-opponent-${g.id}-${p.id}'),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1,
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The US Chess rating and its change, ticked to include it in the update.
class _ProposedRating extends StatelessWidget {
  const _ProposedRating({required this.player, required this.draft});
  final Player player;
  final RatingRefresh draft;

  @override
  Widget build(BuildContext context) {
    final p = player;
    final problem = draft.problem(p);
    final proposed = draft.proposed(p);
    final highlight = problem == null && draft.largeChange(p);
    final colors = Theme.of(context).colorScheme;
    final m = draft.observations[p.id];
    // Numbers wherever US Chess gave an answer: unrated reads UNR, an
    // unchanged rating ±0. Other problems keep their reason.
    final unrated = draft.unratedAtUscf(p);
    final numbers =
        proposed != null &&
        proposed > 0 &&
        (problem == null || draft.upToDate(p));
    final shown = unrated
        ? 'UNR'
        : numbers
        ? '$proposed'
        : null;
    final change = unrated
        // The entered rating stays; US Chess never replaces it with UNR.
        ? (p.rating == 0 ? '±0' : 'keep ${p.rating}')
        : numbers
        ? ratingChange(draft, p)
        : null;
    final review = Tooltip(
      message: [
        ?problem,
        if (m != null) 'Supplement ${m.supplementDate ?? 'date unavailable'}',
      ].join('\n'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlainCheckbox(
            key: ValueKey('approve-rating-${p.id}'),
            label: 'Apply US Chess rating for ${p.name}',
            value: problem == null && draft.selected.contains(p.id),
            onChanged: draft.busy || problem != null
                ? null
                : (value) => draft.select(p, value == true),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              draft.missingId(p)
                  ? TextSpan(
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Icon(
                            Icons.error_outline,
                            size: 16,
                            color: attentionColor(colors),
                          ),
                        ),
                        TextSpan(
                          text: ' No US Chess ID',
                          style: TextStyle(
                            color: attentionColor(colors),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    )
                  : shown == null
                  ? TextSpan(
                      // The first sentence fits; the tooltip has the rest.
                      text: problem?.split('. ').first ?? '—',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : TextSpan(
                      children: [
                        TextSpan(
                          text: shown,
                          style: TextStyle(
                            fontFamily: 'SourceCodePro',
                            fontWeight: highlight
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: problem == null
                                ? null
                                : colors.onSurfaceVariant,
                          ),
                        ),
                        if (change != null)
                          TextSpan(
                            text: '  $change',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: highlight
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: highlight
                                  ? attentionColor(colors)
                                  : colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    return Container(
      key: ValueKey('rating-proposal-${p.id}'),
      width: _columnWidth(context, RosterColumns.proposal) - 12,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Flexible(child: review),
          // Right after the change it explains, so it is not read as a
          // flag on the US Chess name in the next column; and beside the
          // tooltip above, not inside it: one reason per hover.
          if (highlight)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: _AttentionMark(
                key: ValueKey('rating-large-${p.id}'),
                reason: p.rating == 0
                    ? 'First rating. Entered as unrated.'
                    : 'Changed by more than 50 points.',
              ),
            ),
        ],
      ),
    );
  }
}

/// "US Chess 2026-10-01", or with the rating system when it is not Regular;
/// the date is left out when the players' supplements differ.
String ratingChoiceHeading(List<RatingChoice> choices) {
  final dates = {for (final c in choices) c.supplementDate};
  final systems = {for (final c in choices) c.system};
  return [
    'US Chess',
    if (systems.length == 1 && systems.single != RatingSystem.regular)
      systems.single.label.toLowerCase(),
    if (dates.length == 1) dates.single,
  ].join(' ');
}

/// The US Chess column's heading, whose tick box puts everyone listed on
/// their supplement rating or back on their entered one.
class _RatingChoiceHeading extends StatelessWidget {
  const _RatingChoiceHeading({
    required this.choices,
    required this.onChooseAll,
  });
  final List<RatingChoice> choices;
  final ValueChanged<bool>? onChooseAll;

  @override
  Widget build(BuildContext context) {
    final using = choices.where((c) => c.usingSupplement).length;
    final all = choices.isNotEmpty && using == choices.length;
    return SizedBox(
      width: _columnWidth(context, RosterColumns.choice),
      child: Tooltip(
        message:
            'Ticked players are paired with their US Chess rating, the '
            'others with their entered rating. This box switches everyone '
            'listed.',
        child: Row(
          children: [
            _HeadingBox(
              PlainCheckbox(
                key: const ValueKey('use-supplement-all'),
                label: 'Use US Chess ratings for everyone listed',
                tristate: true,
                value: all
                    ? true
                    : using == 0
                    ? false
                    : null,
                // Some or none ticked: tick them all. All: untick.
                onChanged: onChooseAll == null
                    ? null
                    : (_) => onChooseAll!(!all),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                ratingChoiceHeading(choices),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A player's US Chess supplement rating beside their entered one, ticked
/// when it is the rating in use. One click switches; Undo takes it back.
class _RatingChoiceCell extends StatelessWidget {
  const _RatingChoiceCell({
    required this.player,
    required this.choice,
    required this.onChoose,
  });
  final Player player;
  final RatingChoice? choice;
  final ValueChanged<bool>? onChoose;

  @override
  Widget build(BuildContext context) {
    final p = player, choice = this.choice;
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final width = _columnWidth(context, RosterColumns.choice);
    if (choice == null) {
      return SizedBox(
        width: width,
        child: Tooltip(
          message: p.memberId.trim().isEmpty
              ? 'No US Chess ID.'
              : 'No US Chess rating to switch to. Refresh from US Chess '
                    'looks it up.',
          child: Padding(
            // Under the ratings, past where the tick boxes sit.
            padding: const EdgeInsets.only(left: 30),
            child: Text('—', style: muted),
          ),
        ),
      );
    }
    final delta = choice.supplement - choice.entered;
    final change = choice.entered == 0
        ? 'from UNR'
        : delta == 0
        ? '±0'
        : '${delta > 0 ? '+' : ''}$delta';
    return SizedBox(
      key: ValueKey('rating-choice-${p.id}'),
      width: width,
      child: Tooltip(
        message: [
          '${choice.system.label} rating, ${choice.supplementDate} supplement',
          if (onChoose == null) PlayerPanelState.ratingLockedNote,
        ].join('\n'),
        child: Row(
          children: [
            PlainCheckbox(
              key: ValueKey('use-supplement-${p.id}'),
              label: 'Use US Chess rating ${choice.supplement} for ${p.name}',
              value: choice.usingSupplement,
              onChanged: onChoose == null
                  ? null
                  : (value) => onChoose!(value == true),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${choice.supplement}',
                      style: TextStyle(
                        fontFamily: 'SourceCodePro',
                        color: choice.usingSupplement
                            ? null
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    TextSpan(
                      text: '  $change',
                      style: muted.copyWith(
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The name US Chess has for the ID, flagged when it looks like somebody
/// else, so a mistyped ID is caught before its rating is used.
class _UscfName extends StatelessWidget {
  const _UscfName({required this.player, required this.draft});
  final Player player;
  final RatingRefresh draft;

  @override
  Widget build(BuildContext context) {
    final p = player;
    final colors = Theme.of(context).colorScheme;
    final m = draft.observations[p.id];
    final mismatch = draft.nameMismatch(p);
    final width = _columnWidth(context, RosterColumns.uscfName);
    if (m == null || m.name.trim().isEmpty) {
      return SizedBox(
        width: width,
        child: Text('—', style: TextStyle(color: colors.onSurfaceVariant)),
      );
    }
    if (!mismatch) {
      return SizedBox(
        key: ValueKey('uscf-name-${p.id}'),
        width: width,
        child: Text(
          m.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      );
    }
    final attention = attentionColor(colors);
    return Tooltip(
      message:
          'Entered as ${p.name}. US Chess has ${m.name} for ${p.memberId}. '
          'Check the ID before updating this rating.',
      child: Semantics(
        label: 'US Chess name ${m.name} differs from the entered name',
        excludeSemantics: true,
        child: SizedBox(
          key: ValueKey('uscf-name-${p.id}'),
          width: width,
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 16, color: attention),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  m.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: attention,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An estimate of the player's regular rating after this event.
class _RatingPreview extends StatelessWidget {
  const _RatingPreview({
    required this.event,
    required this.player,
    required this.section,
  });
  final Event event;
  final Player player;
  final Section? section;

  @override
  Widget build(BuildContext context) {
    final preview = previewRating(event, section, player);
    final change = preview.change;
    return SizedBox(
      width: _columnWidth(context, RosterColumns.preview),
      child: Tooltip(
        message:
            preview.reason ??
            'Approximate regular rating from ${preview.games} completed played games, using starting opponent ratings.',
        child: Text(
          preview.rating == null
              ? '—'
              : '≈${preview.rating} (${change! > 0 ? '+' : ''}$change)',
          key: ValueKey('rating-preview-${player.id}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'SourceCodePro'),
        ),
      ),
    );
  }
}
