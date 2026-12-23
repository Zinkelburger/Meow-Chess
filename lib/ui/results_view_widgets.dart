part of 'results_view.dart';

/// The widest a pane of boards grows, before text scaling.
const _widestPane = 736.0 + 2 * pageGutter;

/// The least width the boards and the crosstable share, and the least of it
/// the boards take, before text scaling. In less, the boards' tools need a
/// second row and names are cut short, so one table goes under the other.
const _leastSplit = 980.0, _leastBoards = 556.0;

/// The least width halved between them. In halves of less, the boards' tools
/// and round buttons wrap while the crosstable has room to spare.
const _leastHalves = 1240.0;
const _board = 40.0, _row = 32.0;

/// The status line's height at least: the completion status and its ring.
const _statusLine = 26.0;

double _scoreWidth(BuildContext context) =>
    math.max(36, MediaQuery.textScalerOf(context).scale(32));

/// The board column grows with the text, so its "Board" heading still fits
/// at large text sizes (it vanished at 200%; found by the UI fuzzer).
double _boardWidth(BuildContext context) =>
    math.max(_board, MediaQuery.textScalerOf(context).scale(_board));

/// The width of a rating beside a name on the boards.
double _ratingWidth(BuildContext context) =>
    math.max(44, MediaQuery.textScalerOf(context).scale(44));

/// Whether the board sheet is wide enough for a rating beside each name.
/// The sheet's width decides, once for all its rows, so a rating never
/// comes or goes with a result.
class _BoardRatings extends InheritedWidget {
  _BoardRatings({
    required this.shown,
    required double width,
    required Widget child,
  }) : super(
         child: SizedBox(width: width, child: child),
       );
  final bool shown;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BoardRatings>()?.shown ??
      false;

  @override
  bool updateShouldNotify(_BoardRatings old) => shown != old.shown;
}

/// Whether the boards share a laptop's width with the crosstable, so the
/// round's heading has to be brief.
class _Narrow extends InheritedWidget {
  const _Narrow({required this.narrow, required super.child});
  final bool narrow;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Narrow>()?.narrow ?? false;

  @override
  bool updateShouldNotify(_Narrow old) => narrow != old.narrow;
}

/// The boards on their sheet, with [footer] under the last one.
typedef _BoardSheet = Widget Function(Widget? footer);

/// The boards and the crosstable: side by side where there is room for two
/// tables, with their headings and toolbars sharing rows, and one above the
/// other otherwise.
class _PairingsLayout extends StatelessWidget {
  const _PairingsLayout({
    required this.sectionId,
    required this.controller,
    required this.onPlayer,
    required this.round,
    required this.crosstableHeading,
    required this.stackedScroll,
    required this.boardHeading,
    required this.boardToolbar,
    required this.notices,
    required this.boardTable,
    required this.legend,
  });
  final String? sectionId;
  final TournamentController controller;
  final void Function(String id, {String? focus}) onPlayer;

  /// The earlier round picked for the boards; null for the current one.
  final int? round;
  final GlobalKey crosstableHeading;
  final ScrollController stackedScroll;
  final Widget boardHeading, boardToolbar, legend;
  final _BoardSheet boardTable;
  final List<Widget> notices;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, layout) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final wide = layout.maxWidth >= _leastHalves * scale;
      // A laptop beside the column kept for a panel: the boards take what
      // two names need, and the crosstable its latest rounds and the points.
      final narrow = !wide && layout.maxWidth >= _leastSplit * scale;
      final split = wide || narrow;
      // A wide gutter with a hairline keeps the two tables distinct.
      final gutter = narrow ? 16.0 : 32.0;
      final room = layout.maxWidth - gutter;
      // Each pane takes half of a wide window, so long names fit, up to
      // a width a row is still easy to read across.
      final boardsWidth = !split
          ? math.min(layout.maxWidth, _widestPane * scale)
          : narrow
          ? math.max(_leastBoards * scale, (room * 0.57).floorToDouble())
          : math.min(room / 2, _widestPane * scale);
      final crossWidth = narrow ? room - boardsWidth : boardsWidth;
      final divider = SizedBox(
        width: gutter,
        child: Center(
          child: VerticalDivider(
            width: 1,
            thickness: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      );
      return _Narrow(
        narrow: narrow,
        child: PlayersView(
          key: ValueKey('crosstable-$sectionId'),
          controller: controller,
          sectionId: sectionId,
          standingsOnly: true,
          onPlayer: onPlayer,
          standingsRoom: (crossWidth - 2 * pageGutter) / scale,
          standingsRound: round,
          standingsNarrow: narrow,
          standingsLayout: (heading, toolbar, table) {
            final crossHeading = KeyedSubtree(
              key: crosstableHeading,
              child: heading,
            );
            if (!split) {
              // The keys stay in sight under the page, as under the boards
              // of a wider window, unless they would take a third of it.
              final docked = layout.maxHeight >= 260 * scale;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('pairings-stacked'),
                      controller: stackedScroll,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: boardsWidth,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              boardHeading,
                              boardToolbar,
                              ...notices,
                              boardTable(docked ? null : legend),
                              const SizedBox(height: 24),
                              crossHeading,
                              toolbar,
                              table,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (docked)
                    SizedBox(
                      width: boardsWidth,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: pageGutter,
                        ),
                        child: legend,
                      ),
                    ),
                ],
              );
            }
            Widget sharedRow(Widget left, Widget right) => IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: crossWidth, child: left),
                  divider,
                  SizedBox(width: boardsWidth, child: right),
                ],
              ),
            );
            // At the top of the pane, so a short table ends at its last row.
            Widget sheet(Widget table) =>
                Align(alignment: Alignment.topLeft, child: table);
            final boards = sheet(boardTable(legend));
            return Column(
              key: const ValueKey('pairings-split'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: layout.maxHeight * 0.6,
                  ),
                  // Each part that scrolls on its own keeps its place in Tab's
                  // way through the page, however far it has scrolled.
                  child: FocusTraversalGroup(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          sharedRow(crossHeading, boardHeading),
                          sharedRow(toolbar, boardToolbar),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: crossWidth,
                        child: FocusTraversalGroup(child: sheet(table)),
                      ),
                      divider,
                      SizedBox(
                        width: boardsWidth,
                        child: FocusTraversalGroup(
                          child: notices.isEmpty
                              ? boards
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ...notices,
                                    Expanded(child: boards),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}

/// Use when a game is still going but the next round must be paired: a
/// result assumed for pairing only, docked beside the boards.
class _AssumePanel extends StatelessWidget {
  const _AssumePanel({
    required this.controller,
    required this.gameId,
    required this.onClose,
  });
  final TournamentController controller;
  final String gameId;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    // C.04.2 3.1: a FIDE section pairs an unfinished game as a draw.
    final fide = c.event!.sections.any(
      (s) =>
          s.fideRated &&
          s.rounds.any((r) => r.games.any((g) => g.id == gameId)),
    );
    return FieldsPanel(
      key: ValueKey('assume-$gameId'),
      controller: c,
      draftKey: 'draft-assume-$gameId',
      title: 'Assume a result for pairing',
      description: fide
          ? 'Use when a game is still going but the next round must be paired. FIDE pairs it as a draw; it does not count for points or ratings.'
          : 'Use when a game is still going but the next round must be paired. This is not a real result and does not count for points or ratings.',
      fields: [
        FieldSpec(
          'score',
          'Assume',
          options: fide
              ? const {'0.5': 'Draw'}
              : const {'0.5': 'Draw', '1': 'White wins', '0': 'Black wins'},
        ),
        const FieldSpec('reason', 'Reason', required: true),
      ],
      values: const {'score': '0.5'},
      saveLabel: 'Assume for pairing',
      onClose: onClose,
      onSave: (values) {
        final outcome = switch (values['score']) {
          '1' => Outcome.whiteWin,
          '0.5' => Outcome.draw,
          '0' => Outcome.blackWin,
          _ => null,
        };
        if (outcome == null) {
          throw const TournamentException('Choose a result.');
        }
        c.setPairingAssumption(gameId, outcome, values['reason']!.trim());
      },
    );
  }
}

/// Compact round heading beside the crosstable heading.
class _RoundLine extends StatelessWidget {
  const _RoundLine({
    required this.title,
    required this.facts,
    required this.mostBoards,
    required this.pastStatus,
    required this.partners,
    required this.onPartners,
    required this.roundNumbers,
    required this.selectedRound,
    required this.showAllRounds,
    required this.onPickRound,
    required this.onShowAll,
  });
  final String title;
  final List<String> facts;

  /// The most boards a round on screen can have; its count reserves the line.
  final int mostBoards;
  final _PastStatus? pastStatus;

  /// A bughouse section still to form its partnerships, before round 1.
  final Section? partners;
  final ValueChanged<Section> onPartners;
  final List<int> roundNumbers;

  /// The one round on screen; null while several are.
  final int? selectedRound;
  final bool showAllRounds;
  final ValueChanged<int> onPickRound;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tabular = const [FontFeature.tabularFigures()];
    // Every piece of the heading is one control tall, so when the chips wrap
    // the title still sits on the same line as the Crosstable title beside it.
    final band = BoxConstraints(
      minHeight: MediaQuery.textScalerOf(context).scale(controlHeight),
    );
    Widget line(Widget child) => ConstrainedBox(
      constraints: band,
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: child,
      ),
    );
    final chips = roundNumbers.length > 1
        ? Semantics(
            label: 'Show round',
            container: true,
            child: ToolbarChips(
              child: Wrap(
                key: const ValueKey('round-selector'),
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final n in roundNumbers)
                    ChoiceChip(
                      chipAnimationStyle: noChipAnimation,
                      label: Text('$n'),
                      showCheckmark: false,
                      selected: selectedRound == n,
                      onSelected: (_) => onPickRound(n),
                    ),
                  ChoiceChip(
                    chipAnimationStyle: noChipAnimation,
                    key: const ValueKey('all-rounds'),
                    label: const Text('All'),
                    showCheckmark: false,
                    selected: showAllRounds,
                    onSelected: (_) => onShowAll(),
                  ),
                ],
              ),
            ),
          )
        : null;
    final toPartners = switch (partners) {
      null => null,
      final s => line(
        TextButton(
          key: const ValueKey('bughouse-partners'),
          onPressed: () => onPartners(s),
          child: const Text('Partners'),
        ),
      ),
    };
    if (_Narrow.of(context)) {
      return PaneHeading(
        child: Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // One width whatever it says, so the chips stay put.
            ConstrainedBox(
              constraints: chips == null
                  ? const BoxConstraints()
                  : BoxConstraints.tightFor(
                      width: MediaQuery.textScalerOf(context).scale(248),
                    ),
              child: _BriefRound(title: title, facts: facts, past: pastStatus),
            ),
            ?toPartners,
            ?chips,
          ],
        ),
      );
    }
    TextSpan heading(List<String> facts) => TextSpan(
      children: [
        TextSpan(
          text: title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.2,
            fontFeatures: tabular,
          ),
        ),
        TextSpan(
          text: '   ${facts.join('  ·  ')}',
          style: TextStyle(
            fontSize: 14,
            color: colors.onSurfaceVariant,
            fontFeatures: tabular,
          ),
        ),
      ],
    );
    // As wide as "12 of 12 results in" for the longest round, so the chips
    // beside it stay put as results go in and another round is picked.
    final widest = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [
          heading([
            for (final f in facts)
              f.replaceFirstMapped(
                RegExp(r'^(?:All |\d+ of )?(\d+) results? in$'),
                (m) {
                  final n = math.max(mostBoards, int.parse(m[1]!));
                  return '$n of $n results in';
                },
              ),
          ]),
        ],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final reserve = widest.width;
    widest.dispose();
    return PaneHeading(
      child: Wrap(
        spacing: 24,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          line(
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: reserve),
              child: Semantics(
                header: true,
                child: Text.rich(
                  key: const ValueKey('round-line'),
                  heading(facts),
                ),
              ),
            ),
          ),
          ?toPartners,
          // The round chips share the title's line, so a section with them
          // is no taller than one without.
          ?chips,
          // After the chips, so picking an earlier round never moves the
          // chip just clicked. Its room is kept whatever it says, so neither
          // picking a round nor Correct a result moves the boards.
          if (chips != null)
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(190),
              child: line(pastStatus ?? const SizedBox.shrink()),
            )
          else if (pastStatus case final status?)
            line(status),
        ],
      ),
    );
  }
}

/// The round's heading where the crosstable leaves it little width: the title
/// with what is read-only beside it, over the results in, or over what an
/// earlier round needs of the director. Two lines in one control's height.
class _BriefRound extends StatelessWidget {
  const _BriefRound({
    required this.title,
    required this.facts,
    required this.past,
  });
  final String title;
  final List<String> facts;
  final _PastStatus? past;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const tabular = [FontFeature.tabularFigures()];
    final muted = TextStyle(
      fontSize: 13,
      height: 1.2,
      color: colors.onSurfaceVariant,
      fontFeatures: tabular,
    );
    final advice = past?.advice;
    return Column(
      key: const ValueKey('round-line'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  fontFeatures: tabular,
                ),
              ),
            ),
            if (past case final past?) Flexible(child: past),
          ],
        ),
        Text(
          advice ?? facts.join('  ·  '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: advice == null
              ? muted
              : muted.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                ),
        ),
      ],
    );
  }
}

/// Find boards, filter missing results, edit pairings, and print.
class _BoardToolbar extends StatelessWidget {
  const _BoardToolbar({
    required this.controller,
    required this.search,
    required this.searchNode,
    required this.searchable,
    required this.onSearchChanged,
    required this.onSearchSubmitted,
    required this.onSearchEscape,
    required this.prelim,
    required this.viewingPast,
    required this.correcting,
    required this.onCorrect,
    required this.onDoneCorrecting,
    required this.onEditPairings,
    required this.editing,
    required this.chooseTab,
    required this.onChangeClosed,
    required this.repair,
    required this.onRepair,
    required this.onRepairRound,
    this.onFlipColors,
    this.onUnpair,
    required this.repairingRound,
    required this.missingOnly,
    required this.onMissingOnly,
    required this.live,
    required this.printTooltip,
    required this.onPrint,
  });
  final TournamentController controller;
  final TextEditingController search;
  final FocusNode searchNode;
  final bool searchable;
  final VoidCallback onSearchChanged, onSearchSubmitted;
  final VoidCallback onSearchEscape;
  final Section? prelim;
  final bool viewingPast, correcting;
  final VoidCallback onCorrect, onDoneCorrecting;

  /// Null hides Edit pairings.
  final VoidCallback? onEditPairings;

  /// Shown over the toolbar while pairings are being edited: none of its
  /// tools apply until that is done.
  final Widget? editing;

  /// Several sections are on screen, and pairings are changed one at a time.
  final bool chooseTab;

  /// The Change pairings menu has closed.
  final VoidCallback onChangeClosed;
  final ({Section section, Round round, List<int> boards})? repair;
  final VoidCallback? onRepair;

  /// Null hides Re-pair round: the round has a result, or is not a Swiss
  /// section's latest round shown alone.
  final VoidCallback? onRepairRound;

  /// Null hides Flip pairing: only round 1 colors come from the coin toss.
  final VoidCallback? onFlipColors;

  /// Null greys Unpair round: a result is in, or no one section is chosen.
  final VoidCallback? onUnpair;

  /// Re-pair round is working, so it waits greyed.
  final bool repairingRound;
  final bool missingOnly;
  final ValueChanged<bool>? onMissingOnly;

  /// Null hides Website results, as does an event that did not come from
  /// a club website.
  final LiveResults? live;
  final String printTooltip;
  final VoidCallback? onPrint;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageGutter, 0, pageGutter, 8),
    child: Stack(
      children: [
        // Kept in place unseen while editing, so the boards keep theirs.
        Visibility(
          visible: editing == null,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: ExcludeFocus(
            excluding: editing != null,
            child: tools(context),
          ),
        ),
        if (editing != null) Positioned.fill(child: editing!),
      ],
    ),
  );

  Widget tools(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SearchField(
        key: const ValueKey('board-search'),
        controller: search,
        focusNode: searchNode,
        enabled: searchable,
        onChanged: onSearchChanged,
        onSubmitted: onSearchSubmitted,
        onEscape: onSearchEscape,
      ),
      if (prelim case final prelim?) HollandFinalsAction(controller, prelim),
      // As wide whichever it is, so picking a round moves nothing beside it.
      ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: MediaQuery.textScalerOf(context).scale(160),
        ),
        child: viewingPast && correcting
            ? OutlinedButton(
                key: const ValueKey('done-correcting'),
                onPressed: onDoneCorrecting,
                child: const Text('Done correcting'),
              )
            : viewingPast
            ? OutlinedButton(
                key: const ValueKey('correct-round'),
                onPressed: onCorrect,
                child: const Text('Correct a result'),
              )
            :
              // One button whatever the round allows, so the toolbar keeps its
              // line when the first result makes Edit pairings and Re-pair
              // round unavailable.
              _ChangePairings(
                onEditPairings: onEditPairings,
                onRepairRound: repairingRound ? null : onRepairRound,
                onFlipColors: repairingRound ? null : onFlipColors,
                onUnpair: repairingRound ? null : onUnpair,
                repair: repair,
                onRepair: onRepair,
                chooseTab: chooseTab,
                onClosed: onChangeClosed,
              ),
      ),
      ToolbarChips(
        child: FilterChip(
          chipAnimationStyle: noChipAnimation,
          label: const Text('Missing only'),
          selected: missingOnly,
          onSelected: onMissingOnly,
        ),
      ),
      // Only for an event whose results the club website can have: one
      // imported from its entry list.
      if (live case final live? when live.available)
        LiveResultsButton(live, enabled: searchable),
      IconButton(
        key: const ValueKey('print-round'),
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        padding: EdgeInsets.zero,
        tooltip: printTooltip,
        onPressed: onPrint,
        icon: const Icon(Icons.print_outlined, size: 18),
      ),
    ],
  );
}

/// The Change pairings menu: edit, re-pair or flip the round on screen, or
/// re-pair the boards that have not started. Always one button; what the
/// round no longer allows is greyed in the menu, so the toolbar never
/// reflows as results come in.
class _ChangePairings extends StatelessWidget {
  const _ChangePairings({
    required this.onEditPairings,
    required this.onRepairRound,
    required this.onFlipColors,
    required this.onUnpair,
    required this.repair,
    required this.onRepair,
    required this.chooseTab,
    required this.onClosed,
  });
  final VoidCallback? onEditPairings, onRepairRound, onFlipColors, onRepair;
  final VoidCallback? onUnpair;
  final bool chooseTab;
  final VoidCallback onClosed;
  final ({Section section, Round round, List<int> boards})? repair;

  @override
  Widget build(BuildContext context) {
    final repair = this.repair;
    final any =
        onEditPairings != null ||
        onRepairRound != null ||
        onFlipColors != null ||
        onUnpair != null ||
        repair != null;
    return MenuAnchor(
      onClose: onClosed,
      builder: (context, menu, _) => Tooltip(
        message: chooseTab && !any
            ? 'Choose a section tab to change its pairings'
            : '',
        child: OutlinedButton.icon(
          key: const ValueKey('change-pairings'),
          icon: const Icon(Icons.expand_more, size: 18),
          iconAlignment: IconAlignment.end,
          label: const Text('Change pairings'),
          onPressed: any
              ? () => menu.isOpen ? menu.close() : menu.open()
              : null,
        ),
      ),
      menuChildren: [
        MenuItemButton(
          key: const ValueKey('edit-pairings'),
          leadingIcon: const Icon(Icons.swap_horiz),
          onPressed: onEditPairings,
          child: const Text('Edit pairings'),
        ),
        MenuItemButton(
          key: const ValueKey('repair-round'),
          leadingIcon: const Icon(Icons.refresh),
          onPressed: onRepairRound,
          child: const Tooltip(
            message:
                'Pair this round again from the entries as they are now: late entries, withdrawals, byes and rating changes',
            child: Text('Re-pair round'),
          ),
        ),
        // Only round 1 colors come from the coin toss.
        if (onFlipColors case final flip?)
          MenuItemButton(
            key: const ValueKey('flip-pairing'),
            leadingIcon: const Icon(Icons.flip),
            onPressed: flip,
            child: const Tooltip(
              message:
                  'Flip the round 1 coin toss: every board swaps colors, so the other player on board 1 has white',
              child: Text('Flip pairing'),
            ),
          ),
        if (repair != null)
          MenuItemButton(
            key: const ValueKey('repair-unstarted'),
            leadingIcon: const Icon(Icons.person_remove_outlined),
            onPressed: repair.boards.isEmpty ? null : onRepair,
            child: Tooltip(
              message: repair.boards.isEmpty
                  ? 'Every board has a result or has started'
                  : 'Pair the boards that have not started again, as after a withdrawal',
              child: const Text('Re-pair unstarted boards'),
            ),
          ),
        MenuItemButton(
          key: const ValueKey('unpair-round'),
          leadingIcon: const Icon(Icons.undo),
          onPressed: onUnpair,
          child: const Tooltip(
            message:
                'Take this round\'s pairings back, before it starts: then move players, change byes or the format, and create pairings again',
            child: Text('Unpair round'),
          ),
        ),
      ],
    );
  }
}

/// Where focus rests after the last missing result, so the next key
/// cannot overwrite a board. Announced as it appears. It sits in the
/// status line under the boards, which is always there, so nothing moves
/// when the last result goes in.
class _AllEntered extends StatelessWidget {
  const _AllEntered({
    required this.doneNode,
    required this.every,
    required this.onFocusChange,
  });
  final FocusNode doneNode;

  /// Every board has a result, not only those listed.
  final bool every;
  final VoidCallback onFocusChange;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Focus(
      focusNode: doneNode,
      onFocusChange: (_) => onFocusChange(),
      child: Semantics(
        liveRegion: true,
        child: Container(
          key: const ValueKey('all-results-entered'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            border: Border.all(
              color: doneNode.hasFocus ? focusRing(colors) : Colors.transparent,
              width: focusRingWidth,
            ),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 16,
                color: colors.onSurface,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  every ? 'All results entered' : 'All matching boards entered',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// In place of the boards when none are listed. With Missing only on,
/// the last result empties the sheet, so this message is then where
/// focus rests. A search that finds nothing says so; without a search or
/// the filter it never reads as one.
class _NoBoards extends StatelessWidget {
  const _NoBoards({
    required this.searched,
    required this.missingOnly,
    required this.allEntered,
    required this.doneNode,
    required this.onFocusChange,
  });
  final bool searched, missingOnly, allEntered;
  final FocusNode doneNode;
  final VoidCallback onFocusChange;

  @override
  Widget build(BuildContext context) {
    if (missingOnly && (!searched || allEntered)) {
      final colors = Theme.of(context).colorScheme;
      return Focus(
        focusNode: doneNode,
        onFocusChange: (_) => onFocusChange(),
        child: Semantics(
          liveRegion: true,
          child: Container(
            key: const ValueKey('all-results-entered'),
            margin: const EdgeInsets.fromLTRB(pageGutter, 4, pageGutter, 12),
            decoration: BoxDecoration(
              border: Border.all(
                color: doneNode.hasFocus
                    ? focusRing(colors)
                    : Colors.transparent,
                width: focusRingWidth,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            child: EmptyState(
              icon: Icons.check_circle_outline,
              title: searched
                  ? 'All matching boards entered'
                  : 'All results entered',
              body: searched
                  ? 'Clear the search or turn off Missing only to see the other boards.'
                  : 'Turn off Missing only to review them.',
            ),
          ),
        ),
      );
    }
    return searched
        ? const EmptyState(
            icon: Icons.search_off,
            title: 'No matching boards',
            body: 'Try another name or board number.',
          )
        : const EmptyState(
            icon: Icons.grid_view_outlined,
            title: 'No boards in this round',
            body: 'Nobody is paired against an opponent in this round.',
          );
  }
}

/// Before there is anything to pair, in place of both tables and their tools:
/// what to do next, with the way there when the workspace gave one.
class _NothingToPair extends StatelessWidget {
  const _NothingToPair({
    required this.noPlayers,
    required this.noSections,
    required this.action,
  });
  final bool noPlayers, noSections;
  final VoidCallback? action;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const ValueKey('nothing-to-pair'),
    padding: const EdgeInsets.fromLTRB(pageGutter, 16, pageGutter, 16),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                noPlayers ? 'No players yet' : 'No section yet',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              noPlayers
                  ? noSections
                        ? 'Add players, then put them in a section to pair them.'
                        : 'Add players to pair them here.'
                  : 'Create a section to pair these players.',
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                key: ValueKey(
                  noPlayers ? 'empty-add-players' : 'empty-new-section',
                ),
                onPressed: action,
                child: Text(noPlayers ? 'Add players' : 'New section'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// A withdrawn player still sitting at a board that has not started:
/// said under the boards, with the way to pair those boards again.
class _WithdrawnNotice extends StatelessWidget {
  const _WithdrawnNotice({required this.gone, required this.onRepair});

  /// Each withdrawn player's name and board.
  final List<(String, int)> gone;

  /// Null while re-pairing is already open.
  final VoidCallback? onRepair;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('repair-notice'),
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      decoration: BoxDecoration(color: colors.secondaryContainer),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            Icons.person_off_outlined,
            size: 18,
            color: colors.onSecondaryContainer,
          ),
          Text(
            gone.length == 1
                ? '${gone.single.$1} withdrew but is still on board ${gone.single.$2}.'
                : '${gone.length} withdrawn players are still on boards that have not started.',
            style: TextStyle(color: colors.onSecondaryContainer),
          ),
          OutlinedButton(
            key: const ValueKey('repair-notice-action'),
            onPressed: onRepair,
            child: const Text('Re-pair unstarted boards'),
          ),
        ],
      ),
    );
  }
}

/// Under the boards: whose result the focused box enters, and the keys.
/// A key that is not a result makes the legend say so.
class _Legend extends StatelessWidget {
  const _Legend({
    required this.line,
    required this.longestLine,
    required this.entered,
    required this.invalidKey,
    required this.drawHint,
    required this.forfeitHint,
  });

  /// The focused box's board and whose result it enters.
  final String? line;

  /// The longest [line] these players can make, whose room is always kept.
  final String longestLine;

  /// The completion status, once every board was entered.
  final Widget? entered;
  final bool invalidKey, drawHint;

  /// The forfeit keys, when the focused board is an open forfeit.
  final String? forfeitHint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('result-legend'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          const lineStyle = TextStyle(fontSize: 13);
          const style = TextStyle(fontSize: 12);
          const bold = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
          final scaler = MediaQuery.textScalerOf(context);
          final direction = Directionality.of(context);
          double height(String text, TextStyle style) {
            final painter = TextPainter(
              text: TextSpan(
                text: text,
                style: DefaultTextStyle.of(context).style.merge(style),
              ),
              textDirection: direction,
              textScaler: scaler,
              maxLines: 2,
            )..layout(maxWidth: box.maxWidth);
            final h = painter.height;
            painter.dispose();
            return h;
          }

          // Each part is as tall as the longest thing it can say at this
          // width, so the sheet keeps its height as the cursor comes and
          // goes, when the last result is entered, and after a wrong key.
          final status = math.max(
            scaler.scale(_statusLine),
            height(longestLine, lineStyle),
          );
          final keys = [
            height(drawKeyHint, bold),
            height(wrongKeyHint, bold),
            height(longestForfeitKeyHint(), style),
            height(resultKeyHint, style),
          ].fold(0.0, math.max);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: status),
                // From the top: a shorter line starts where a longer one did.
                child: Align(
                  alignment: Alignment.topLeft,
                  heightFactor: 1,
                  child:
                      entered ??
                      (line == null
                          ? const SizedBox.shrink()
                          : Text(
                              line!,
                              key: const ValueKey('entry-context'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: lineStyle,
                            )),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: keys),
                child: Semantics(
                  liveRegion: invalidKey,
                  child: Text(
                    invalidKey && drawHint
                        ? drawKeyHint
                        : invalidKey
                        ? wrongKeyHint
                        : forfeitHint ?? resultKeyHint,
                    key: const ValueKey('result-key-legend'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: (invalidKey ? bold : style).copyWith(
                      color: invalidKey
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shown while an earlier round is on screen, so nobody enters this
/// round's results there by mistake. Typing into a locked box says how.
class _PastStatus extends StatelessWidget {
  const _PastStatus({
    required this.correcting,
    required this.nudged,
    required this.what,
  });
  final bool correcting, nudged;

  /// What is read-only, in words.
  final String what;

  /// What the director does next, where the heading has a line for it.
  String? get advice => correcting
      ? 'Review each change before saving'
      : nudged
      ? 'Choose Correct a result to change it'
      : null;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = correcting ? colors.error : colors.onSurfaceVariant;
    final brief = _Narrow.of(context);
    final text = brief
        ? correcting
              ? 'Correcting'
              : what
        : correcting
        ? 'Correcting · review each change before saving'
        : nudged
        ? '$what · choose Correct a result to change it'
        : what;
    return Row(
      key: const ValueKey('past-round-banner'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          correcting ? Icons.edit_outlined : Icons.lock_outline,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 4),
        Flexible(
          // Two lines of its fixed room; hovering shows a long section
          // name in full.
          child: Tooltip(
            message: text,
            child: Text(
              text,
              maxLines: brief ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 1.2,
                color: nudged && !correcting ? colors.onSurface : color,
                fontWeight: nudged && !correcting ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Editing pairings: how to swap two players, what is wrong with the pairings
/// as they stand, and the way out. It lies over the boards' toolbar, whose
/// room it takes, so neither starting to edit nor a click moves a board.
class _SwapBar extends StatelessWidget {
  const _SwapBar({
    required this.picked,
    required this.problem,
    required this.someStarted,
    required this.concerns,
    required this.onDone,
  });

  /// The name of the player picked first, if one is.
  final String? picked;

  /// Why the last swap was refused.
  final String? problem;

  /// Some boards already have a result, so their players cannot be picked.
  final bool someStarted;

  /// Players who have met, asked not to, or are team-mates kept apart. They
  /// may stay paired: the director decides.
  final List<String> concerns;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = colors.onSecondaryContainer;
    final prompt = picked == null
        ? 'Click two players to swap them. Two on one board swap colors.'
              '${someStarted ? ' Boards with a result stay.' : ''}'
        : 'Swap $picked with… Click another player, or $picked again to cancel.';
    final warning =
        problem ??
        switch (concerns.length) {
          0 => null,
          1 => concerns.single,
          final n => '$n pairings to check: ${concerns.join(' ')}',
        };
    return Container(
      key: const ValueKey('swap-banner'),
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Icon(Icons.swap_horiz, size: 18, color: ink),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A warning needs both lines more than what to click does.
                if (warning == null || picked != null)
                  Flexible(
                    child: Text(
                      prompt,
                      maxLines: warning == null ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.2, color: ink),
                    ),
                  ),
                if (warning != null)
                  Flexible(
                    child: Semantics(
                      liveRegion: true,
                      // Two lines may not hold it all; hovering does.
                      child: Tooltip(
                        message: problem ?? concerns.join('\n'),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 14,
                              color: ink,
                              semanticLabel: 'Caution',
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                warning,
                                key: const ValueKey('swap-warning'),
                                maxLines: picked == null ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.2,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('done-swapping'),
            onPressed: onDone,
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 28)),
            child: const Text('Done editing'),
          ),
        ],
      ),
    );
  }
}

/// A quad round that posting would refuse is not shown; say why.
class _ScheduleIssue extends StatelessWidget {
  const _ScheduleIssue({required this.sectionId, required this.text});
  final String sectionId, text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: ValueKey(('quad-schedule-issue', sectionId)),
      margin: const EdgeInsets.fromLTRB(pageGutter, 0, pageGutter, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: TextStyle(color: colors.onErrorContainer)),
    );
  }
}

/// The ruled sheet the boards sit on, with a column header that stays put
/// while the boards scroll under it.
class _BoardFrame extends StatelessWidget {
  const _BoardFrame({required this.scroll, required this.items, this.footer});
  final ScrollController scroll;
  final List<WidgetBuilder> items;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // The sheet built in full, for the layouts that are not lazy.
    Widget whole(BuildContext context) => StickyTable(
      head: const _BoardColumns(),
      rows: [for (final item in items) item(context), ?footer],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep player names and inline actions readable at enlarged text sizes.
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final width = constraints.maxWidth.clamp(
          520 * scale,
          _widestPane * scale,
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _BoardRatings(
            shown: width >= 640 * scale,
            width: width,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(pageGutter, 4, pageGutter, 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: !constraints.hasBoundedHeight
                    ? whole(context)
                    : constraints.maxHeight <
                          MediaQuery.textScalerOf(context).scale(150)
                    ? SingleChildScrollView(
                        controller: scroll,
                        child: whole(context),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _BoardColumns(),
                          // Lazy: a round of hundreds of boards builds only
                          // those on screen, so entering a result stays quick.
                          // Shrink-wrapped so a short round's sheet ends at
                          // its last board; it still lays out only what shows.
                          Flexible(
                            child: ListView.builder(
                              controller: scroll,
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              itemCount: items.length,
                              itemBuilder: (context, i) => items[i](context),
                            ),
                          ),
                          ?footer,
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Before round 1: the board sheet with nothing filled in, one row per
/// board the section will need, so nothing moves when pairings arrive.
class _BlankSheet extends StatelessWidget {
  const _BlankSheet({
    required this.event,
    required this.sections,
    required this.everySection,
    required this.scroll,
    required this.footer,
  });

  /// The keys, as under the boards to come.
  final Widget? footer;
  final Event event;
  final List<Section> sections;
  final bool everySection;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget box() => Container(
      width: _scoreWidth(context),
      height: 24,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
    );
    Widget row(String label, {bool bye = false}) => Container(
      constraints: const BoxConstraints(minHeight: _row),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _boardWidth(context),
            child: Text(label, style: muted),
          ),
          if (bye) SizedBox(width: _scoreWidth(context)) else box(),
          const Spacer(),
          if (!bye) box(),
        ],
      ),
    );
    final items = <Widget>[];
    for (final s in sections) {
      final entrants = s.players
          .where((id) => !event.player(id).withdrawn)
          .length;
      if (everySection) {
        items.add(
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              border: Border(
                top: BorderSide(color: colors.outlineVariant),
                bottom: BorderSide(color: colors.outlineVariant),
              ),
            ),
            child: Text(
              s.name,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
      for (var board = 1; board <= entrants ~/ 2; board++) {
        items.add(row('${s.boardStart + board - 1}'));
      }
      if (entrants.isOdd) items.add(row('Bye', bye: true));
    }
    return KeyedSubtree(
      key: const ValueKey('blank-board-sheet'),
      child: Semantics(
        label: 'Boards appear here when pairings are created.',
        child: _BoardFrame(
          scroll: scroll,
          footer: footer,
          items: [for (final item in items) (_) => item],
        ),
      ),
    );
  }
}

class _BoardColumns extends StatelessWidget {
  const _BoardColumns();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('board-column-header'),
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: DefaultTextStyle.merge(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colors.onSurfaceVariant,
        ),
        child: Row(
          children: [
            SizedBox(width: _boardWidth(context), child: const Text('Board')),
            SizedBox(
              width: _scoreWidth(context),
              child: Text('Score', textAlign: TextAlign.center),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('White')),
            SizedBox(width: 12),
            if (_BoardRatings.of(context))
              for (var side = 0; side < 2; side++) ...[
                SizedBox(
                  width: _ratingWidth(context),
                  child: Text('Rating', textAlign: TextAlign.right),
                ),
                SizedBox(width: 12),
              ],
            Expanded(child: Text('Black', textAlign: TextAlign.right)),
            SizedBox(width: 12),
            SizedBox(
              width: _scoreWidth(context),
              child: Text('Score', textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }
}

/// Section name above its boards when every section is on screen.
class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.section,
    required this.round,
    required this.allRounds,
  });
  final Section section;
  final Round round;

  /// Every round of the section is on screen, so the heading names it.
  final bool allRounds;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: ValueKey('board-round-heading-${section.id}-${round.number}'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        border: Border(
          top: BorderSide(color: colors.outlineVariant),
          bottom: BorderSide(color: colors.outlineVariant),
        ),
      ),
      child: Text(
        allRounds ? '${section.name} · Round ${round.number}' : section.name,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _ScoreGroup extends StatelessWidget {
  const _ScoreGroup({required this.points});
  final int points;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      color: colors.surfaceContainerLow.withValues(alpha: 0.5),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Text(
        pointsText(points),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// A bye, listed after the boards.
class _ByeRow extends StatelessWidget {
  const _ByeRow({
    required this.controller,
    required this.bye,
    required this.player,
    required this.round,
    required this.every,
    required this.swapping,
    required this.picked,
    required this.concern,
    required this.onPickSwap,
    required this.onShowPlayer,
    required this.onMenu,
  });
  final TournamentController controller;
  final ByeAward bye;
  final Player player;
  final int round;

  /// Every round is on screen, so the keys name the round too.
  final bool every;

  /// While pairings are edited and the bye can go to someone else: whether
  /// this player is the one picked, or worth a second look.
  final bool swapping, picked, concern;
  final ValueChanged<String> onPickSwap;
  final void Function(String id, {String? focus}) onShowPlayer;
  final void Function(String id, Offset at) onMenu;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final p = player, b = bye;
    final name = Text(
      p.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14),
    );
    // The whole row answers a right-click, as a board's names do.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: swapping
          ? null
          : (details) => onMenu(p.id, details.globalPosition),
      child: Container(
        key: ValueKey(every ? 'bye-${p.id}-$round' : 'bye-${p.id}'),
        constraints: const BoxConstraints(minHeight: _row),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: _boardWidth(context),
              child: Text(
                'Bye',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(
              width: _scoreWidth(context),
              child: Text(
                halves(b.points),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 12),
            if (swapping) ...[
              Expanded(
                child: _SwapName(
                  key: ValueKey('swap-bye-${p.id}'),
                  picked: picked,
                  concern: concern,
                  onPick: () => onPickSwap(p.id),
                  child: name,
                ),
              ),
              // Framed as wide as White's name on the boards above.
              const Spacer(),
            ] else
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  spacing: 8,
                  children: [
                    // The grid is one Tab stop; names are not.
                    Flexible(
                      child: ExcludeFocusTraversal(
                        child: InkWell(
                          key: ValueKey(
                            every
                                ? 'bye-player-${p.id}-$round'
                                : 'bye-player-${p.id}',
                          ),
                          onTap: () => onShowPlayer(p.id),
                          child: name,
                        ),
                      ),
                    ),
                    // The points are in the score column; a pairing bye needs
                    // no further words.
                    if (!b.allocated)
                      Text(
                        b.reason.toLowerCase(),
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A player's name while pairings are edited: framed, and picked with a
/// click. The frame is drawn around the name, outside its place in the row:
/// the row is no taller than when the boards are only read, so starting to
/// edit moves nothing.
class _SwapName extends StatelessWidget {
  const _SwapName({
    required this.picked,
    required this.concern,
    required this.onPick,
    required this.child,
    super.key,
  });
  final bool picked, concern;
  final VoidCallback onPick;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final look = attentionColor(colors);
    return Semantics(
      selected: picked,
      button: true,
      hint: concern ? 'Pairing to check' : null,
      child: InkWell(
        canRequestFocus: false,
        onTap: onPick,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              left: -6,
              right: -6,
              top: -2,
              bottom: -2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: picked
                      ? colors.primary.withValues(alpha: 0.12)
                      : concern
                      ? look.withValues(alpha: 0.12)
                      : null,
                  border: Border.all(
                    color: picked
                        ? colors.primary
                        : concern
                        ? look
                        : colors.outlineVariant,
                    width: picked || concern ? 2 : 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            SizedBox(width: double.infinity, child: child),
          ],
        ),
      ),
    );
  }
}

/// One board: its number, a score box either side, and the two players.
class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.controller,
    required this.row,
    required this.before,
    required this.locked,
    required this.past,
    required this.swappable,
    required this.swapPick,
    required this.concerns,
    required this.entryBox,
    required this.whiteBox,
    required this.blackBox,
    required this.onTap,
    required this.onShowPlayer,
    required this.onMenu,
    required this.onPickSwap,
    required this.onWithdraw,
  });
  final TournamentController controller;
  final BoardRow row;

  /// Each player's score before the round, when the boards are grouped.
  final Map<String, int>? before;

  /// Read-only: an earlier round, while not correcting.
  final bool locked;

  /// An earlier round, correcting or not.
  final bool past;

  /// While pairings are edited, the players who can be picked; empty
  /// otherwise.
  final Set<String> swappable;
  final String? swapPick;

  /// While swapping, the players whose pairing is worth a second look.
  final Set<String> concerns;
  final String? entryBox;
  final Widget whiteBox, blackBox;
  final VoidCallback onTap;
  final void Function(String id, {String? focus}) onShowPlayer;
  final void Function(String id, Offset at) onMenu;
  final ValueChanged<String> onPickSwap;
  final ValueChanged<String> onWithdraw;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final e = c.event!, colors = Theme.of(context).colorScheme;
    final g = row.game;
    final white = e.player(g.white), black = e.player(g.black);
    Widget name(Player p, {required bool right}) {
      final score = before?[p.id];
      // A bughouse side is both partners: "Chen / Patel".
      final partner = p.id == g.white ? g.whitePartner : g.blackPartner;
      final who = Text(
        partner.isEmpty ? p.name : '${p.name} / ${e.player(partner).name}',
        style: const TextStyle(fontSize: 14),
        textAlign: right ? TextAlign.right : TextAlign.left,
        maxLines: partner.isEmpty ? 1 : 2,
        overflow: TextOverflow.ellipsis,
      );
      // A score of its own is never what a long name cuts off.
      final Widget label;
      if (score == null) {
        label = who;
      } else {
        final own = Text(
          '(${halves(score)})',
          style: TextStyle(
            fontSize: 14,
            color: colors.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
        label = Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: right
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          spacing: 8,
          children: [
            if (right) own,
            Flexible(child: who),
            if (!right) own,
          ],
        );
      }
      if (swappable.contains(p.id)) {
        return _SwapName(
          key: ValueKey('round-player-${g.id}-${p.id}'),
          picked: swapPick == p.id,
          concern: concerns.contains(p.id),
          onPick: () => onPickSwap(p.id),
          child: label,
        );
      }
      void menu(Offset at) => onMenu(p.id, at);
      // The grid is one Tab stop, so names are not: Space on a score box
      // opens that player's details, Shift+F10 their menu.
      final playerLink = ExcludeFocusTraversal(
        child: Tooltip(
          message: '${p.name} · Double-click for player details',
          child: ContextMenuKeys(
            onMenu: menu,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): () =>
                    onShowPlayer(p.id),
                const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                    onShowPlayer(p.id),
              },
              child: Semantics(
                button: true,
                hint: 'Opens player details',
                child: InkWell(
                  key: ValueKey('round-player-${g.id}-${p.id}'),
                  onSecondaryTapDown: (details) => menu(details.globalPosition),
                  onDoubleTap: () => onShowPlayer(p.id),
                  child: label,
                ),
              ),
            ),
          ),
        ),
      );
      final forfeited =
          g.outcome == Outcome.doubleForfeit ||
          (p.id == g.white && g.outcome == Outcome.blackForfeit) ||
          (p.id == g.black && g.outcome == Outcome.whiteForfeit);
      if (!forfeited || past) return playerLink;
      // On the name's line, compact, so a no-show keeps the row its height
      // and the boards below stay where they were.
      final extra = p.withdrawn
          ? Text(
              'Withdrawn',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            )
          : // Reached with Tab only from this board's score boxes.
            ExcludeFocusTraversal(
              excluding: !{
                boxKey(g.id, true),
                boxKey(g.id, false),
              }.contains(entryBox),
              child: Tooltip(
                message: statusLabel(e, StatusAction.withdraw, [p.id]),
                child: TextButton(
                  key: ValueKey('withdraw-${g.id}-${p.id}'),
                  onPressed: () => onWithdraw(p.id),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 24),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    textStyle: buttonTextOf(12),
                  ),
                  // One word, so the name keeps its room and its one line; the
                  // tooltip has the player card's whole wording.
                  child: Text(
                    'Withdraw',
                    semanticsLabel: statusLabel(e, StatusAction.withdraw, [
                      p.id,
                    ]),
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
            );
      return Row(
        mainAxisAlignment: right
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: right
            ? [extra, const SizedBox(width: 6), Flexible(child: playerLink)]
            : [Flexible(child: playerLink), const SizedBox(width: 6), extra],
      );
    }

    return GestureDetector(
      key: ValueKey('game-${g.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: _row),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: Semantics(
          label:
              'Round ${row.round.number}, board ${g.board}, ${white.name} versus ${black.name}: ${g.outcome.label}${locked ? ', read-only' : ''}',
          child: Row(
            children: [
              SizedBox(
                width: _boardWidth(context),
                child: Text(
                  '${g.board}${row.section.doubleGames ? '·${g.leg}' : ''}',
                  style: TextStyle(
                    fontSize: 14,
                    // With its result in, a board steps back.
                    fontWeight: g.outcome.resolved ? null : FontWeight.w600,
                    color: g.outcome.resolved
                        ? colors.onSurfaceVariant
                        : colors.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              whiteBox,
              const SizedBox(width: 12),
              Expanded(child: name(white, right: false)),
              const SizedBox(width: 12),
              if (_BoardRatings.of(context))
                for (final p in [white, black]) ...[
                  SizedBox(
                    width: _ratingWidth(context),
                    child: Text(
                      // A bughouse side is two players.
                      row.section.format == Format.bughouse
                          ? ''
                          : chartRating(e, row.section, p),
                      key: ValueKey('board-rating-${g.id}-${p.id}'),
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              Expanded(child: name(black, right: true)),
              const SizedBox(width: 12),
              blackBox,
            ],
          ),
        ),
      ),
    );
  }
}

/// One player's score box: the mark for their result, and the focus that
/// takes result keys.
class _ScoreBox extends StatelessWidget {
  const _ScoreBox({
    required this.controller,
    required this.row,
    required this.white,
    required this.node,
    required this.locked,
    required this.entry,
    required this.onKey,
    required this.onFocusChange,
    required this.onTap,
    required this.onMenu,
  });
  final TournamentController controller;
  final BoardRow row;
  final bool white;
  final FocusNode node;
  final bool locked;

  /// The one box Tab enters the grid at.
  final bool entry;
  final KeyEventResult Function(KeyEvent event) onKey;
  final VoidCallback onFocusChange, onTap;
  final void Function(String id, Offset at) onMenu;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final colors = Theme.of(context).colorScheme, g = row.game;
    final lock = locked;
    node.skipTraversal = !entry;
    final focused = node.hasFocus;
    final owner = c.event!.player(white ? g.white : g.black);
    final assumed = !g.outcome.resolved && g.pairingAssumption != null;
    // Unfinished, disputed and assumed results each look different from an
    // empty box, so none of them reads as "not reported yet".
    final (mark, caption) = switch (g.outcome) {
      // A game still going may carry an assumption for pairing.
      Outcome.unfinished when assumed => (
        '(${scoreMark(g.pairingAssumption!, white: white)})',
        'playing',
      ),
      Outcome.unfinished => ('', 'playing'),
      Outcome.disputed => ('?', 'disputed'),
      _ when assumed => (
        '(${scoreMark(g.pairingAssumption!, white: white)})',
        'assumed',
      ),
      _ => (scoreMark(g.outcome, white: white), null),
    };
    final width = _scoreWidth(context);
    final height = math.max(
      24.0,
      MediaQuery.textScalerOf(context).scale(14) + 8,
    );
    final odd = g.outcome == Outcome.disputed;
    final spoken = switch (g.outcome) {
      Outcome.unreported when assumed =>
        'assumed ${mark.replaceAll(RegExp('[()]'), '')} for pairing only',
      Outcome.unreported => 'no result',
      Outcome.unfinished when assumed =>
        'still playing, assumed ${mark.replaceAll(RegExp('[()]'), '')} for pairing only',
      Outcome.unfinished => 'still playing',
      Outcome.disputed => 'disputed',
      Outcome.doubleForfeit => 'double forfeit',
      _ when !g.outcome.played => mark == 'X' ? 'won by forfeit' : 'forfeited',
      _ => mark,
    };
    return ContextMenuKeys(
      onMenu: (at) => onMenu(owner.id, at),
      child: Focus(
        focusNode: node,
        onKeyEvent: (_, event) => onKey(event),
        // Also called when only the traversal order changed.
        onFocusChange: (has) {
          if (has != focused) onFocusChange();
        },
        child: KeepWhileFocused(
          node: node,
          child: Semantics(
            label:
                '${owner.name}\'s score: $spoken${lock ? ', read-only' : ''}',
            child: Tooltip(
              message: assumed
                  ? 'Assumed for pairing only: ${g.pairingReason}'
                  : odd
                  ? g.outcome.label
                  : '',
              child: MouseRegion(
                cursor: lock
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.text,
                child: GestureDetector(
                  key: ValueKey('score-${g.id}-${white ? 'w' : 'b'}'),
                  onTap: onTap,
                  // A word under the mark, such as "disputed", takes the room
                  // around the box, not more of the row: the boards stay where
                  // they are as games are marked.
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: OverflowBox(
                      minWidth: width,
                      maxWidth: width + 16,
                      minHeight: height,
                      maxHeight: double.infinity,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: scoreBoxLook(
                          colors,
                          waiting: !g.outcome.resolved,
                          focused: focused,
                          locked: lock,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (mark.isNotEmpty || caption == null)
                              Text(
                                mark,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1,
                                  color: odd
                                      ? colors.error
                                      : assumed
                                      ? colors.onSurfaceVariant
                                      : colors.onSurface,
                                ),
                              ),
                            // One line whatever the font: a word broken in two
                            // reads badly and makes the row taller.
                            if (caption != null)
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  caption,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1,
                                    color: odd
                                        ? colors.error
                                        : colors.onSurfaceVariant,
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
            ),
          ),
        ),
      ),
    );
  }
}
