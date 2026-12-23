import '../application/member_lookup.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../application/failures.dart';
import '../application/member_lookup_batch.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/us_chess.dart';
import '../domain/fide.dart';
import '../domain/fixed_schedule.dart';
import '../infrastructure/browser_download.dart';
import '../infrastructure/dbf_export.dart';
import '../infrastructure/event_folder.dart';
import '../infrastructure/fide_export.dart';
import 'pane_controls.dart';
import 'dialogs.dart';
import 'awards_view.dart';
import 'membership_style.dart' show attentionColor;
import 'panels.dart';
import '../infrastructure/reports.dart' show ReportKind;
import 'drafts.dart';
import 'event_panel.dart';
import 'fide_list_panel.dart';
import 'player_panel.dart';
import 'side_panel.dart';
import 'theme.dart' show buttonTextOf, controlHeight, pageGutter;
import '../infrastructure/member_directory.dart';
import 'select.dart';
import 'workspace_status.dart' show showUndoNotice;

class ReportsView extends StatefulWidget {
  const ReportsView({
    required this.controller,
    this.onResults,
    this.onPlayers,
    this.onBackups,
    this.memberLookup = fetchMembership,
    super.key,
  });
  final TournamentController controller;
  final ValueChanged<String?>? onResults, onPlayers;
  final VoidCallback? onBackups;
  final MemberLookup memberLookup;
  @override
  State<ReportsView> createState() => _ReportsViewState();
}

/// One "Fetch missing states" run. It belongs to the controller, not to the
/// Reports view: leaving Reports mid-fetch still saves the states found, in
/// one audited revision, and coming back shows the run's progress and its
/// last notice instead of offering a second run.
class _StateFetch extends ChangeNotifier {
  bool running = true;
  String? notice;

  void report(String? text, {bool finished = false}) {
    notice = text;
    if (finished) running = false;
    notifyListeners();
  }
}

/// The latest state fetch for each controller; it goes with the controller.
final _stateFetches = Expando<_StateFetch>('state fetch');

class _ReportsViewState extends State<ReportsView> {
  final detailsKey = GlobalKey<ReportDetailsState>();
  final scroll = ScrollController();

  /// The headings of the page's jobs, which the overview jumps to.
  final awardsHeading = FocusNode(debugLabel: 'awards heading'),
      usChessHeading = FocusNode(debugLabel: 'US Chess report heading'),
      fideHeading = FocusNode(debugLabel: 'FIDE report heading');
  bool showAdvice = false, showFideAdvice = false;

  /// The controller's latest state fetch, which this view listens to.
  _StateFetch? _fetch;
  bool get fetchingStates => _fetch?.running ?? false;
  String? get stateNotice => _fetch?.notice;
  TournamentController get controller => widget.controller;
  @override
  void initState() {
    super.initState();
    _follow();
    final saved = controller.workspaceState.readMap('reports-view');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.jumpTo(
          (saved["scroll"] as num? ?? 0).toDouble().clamp(
            0,
            scroll.position.maxScrollExtent,
          ),
        );
      }
    });
    scroll.addListener(() {
      controller.workspaceState.writeMap('reports-view', {
        "scroll": scroll.offset,
      });
    });
  }

  @override
  void didUpdateWidget(ReportsView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) _follow();
  }

  @override
  void dispose() {
    _fetch?.removeListener(_fetchChanged);
    scroll.dispose();
    awardsHeading.dispose();
    usChessHeading.dispose();
    fideHeading.dispose();
    super.dispose();
  }

  /// Listens to the latest state fetch of [controller].
  void _follow() {
    _fetch?.removeListener(_fetchChanged);
    _fetch = _stateFetches[controller]?..addListener(_fetchChanged);
  }

  void _fetchChanged() {
    if (mounted) setState(() {});
  }

  void repair(ReportRepair action) {
    final dock = Dock.maybeOf(context);
    switch (action.destination) {
      case ReportDestination.report:
        detailsKey.currentState?.focusField(action.field ?? 'city');
      case ReportDestination.results:
        widget.onResults?.call(action.id);
      case ReportDestination.players:
        widget.onPlayers?.call(action.id);
      case ReportDestination.event:
        dock?.show(
          ('report-event', action.field),
          ListenableBuilder(
            listenable: controller,
            builder: (_, _) => EventPanel(
              key: ValueKey('report-event-${action.field}'),
              controller: controller,
              initialField: action.field,
              onClose: dock.close,
            ),
          ),
        );
      case ReportDestination.player:
        dock?.show(
          ('report-player', action.id, action.field),
          ListenableBuilder(
            listenable: controller,
            builder: (_, _) {
              final player = controller.event!.players
                  .where((p) => p.id == action.id)
                  .firstOrNull;
              if (player == null) {
                return SidePanel(
                  title: 'Player removed',
                  onClose: dock.close,
                  children: const [
                    Text('This player is no longer in the event.'),
                  ],
                );
              }
              return PlayerPanel(
                key: ValueKey('report-player-${action.id}-${action.field}'),
                controller: controller,
                player: player,
                focusField: action.field,
                onClose: dock.close,
              );
            },
          ),
        );
      case ReportDestination.section:
        if (action.id != null && dock != null) {
          dock.show((
            'report-section',
            action.id,
          ), sectionSettingsPanel(controller, action.id!, dock.close));
        }
    }
  }

  /// Brings a job to the top of the page and puts the focus on its title.
  void _jump(FocusNode heading) {
    final target = heading.context;
    if (target == null) return;
    Scrollable.ensureVisible(target);
    if (scroll.hasClients) {
      // Room for the title's ring under the overview.
      scroll.jumpTo(
        (scroll.offset - 12).clamp(0, scroll.position.maxScrollExtent),
      );
    }
    // The page takes the focus on any click, so ask after it has.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) heading.requestFocus();
    });
  }

  /// Saves whatever is typed and not saved yet, here or in the docked
  /// panel, so a file never goes out with the old details. False, with the
  /// problem shown, when something cannot be saved.
  bool saveTyped(BuildContext context) =>
      (detailsKey.currentState?.saveBeforeLeaving() ?? true) &&
      (Dock.maybeOf(context)?.canLeave() ?? true);

  Future<void> exportRating(BuildContext context) async {
    if (!saveTyped(context)) return;
    final event = controller.event!;
    try {
      final String path;
      if (kIsWeb) {
        path = 'meow-r${event.revision}.zip';
        downloadFile(path, ratingPackageZip(event));
      } else {
        final folder =
            eventFolder(controller.repository) ??
            await getDirectoryPath(confirmButtonText: 'Save here');
        if (folder == null) return;
        path = await writeRatingPackage(event, folder);
      }
      if (controller.event?.id == event.id) {
        controller.secondaryBackup();
        controller.repository.writePreference(
          'lastExport',
          '$path|${event.revision}',
        );
        if (mounted) setState(() {});
      }
    } catch (e) {
      if (context.mounted) showFailure(context, e);
    }
  }

  Future<void> exportFide(BuildContext context) async {
    if (!saveTyped(context)) return;
    final event = controller.event!;
    try {
      final String path;
      if (kIsWeb) {
        path = 'meow-fide-r${event.revision}.zip';
        downloadFile(path, fideReportZip(event));
      } else {
        final folder =
            eventFolder(controller.repository) ??
            await getDirectoryPath(confirmButtonText: 'Save here');
        if (folder == null) return;
        path = await writeFideReport(event, folder);
      }
      if (controller.event?.id == event.id) {
        controller.secondaryBackup();
        controller.repository.writePreference(
          'lastFideExport',
          '$path|${event.revision}',
        );
        if (mounted) setState(() {});
      }
    } catch (e) {
      if (context.mounted) showFailure(context, e);
    }
  }

  /// Players in reported sections who have no state yet.
  List<Player> _stateless(Event e) => [
    for (final s in reportedSections(e))
      for (final id in s.players)
        if (e.player(id).state.isEmpty) e.player(id),
  ];

  Future<void> _fetchStates() async {
    final c = controller, event = controller.event!;
    final lookup = widget.memberLookup;
    final players = _stateless(event);
    final lookups = players.where((p) => p.memberId.isNotEmpty).length;
    // One batch produces one audited membership save, including partial success.
    final found = <String, Json>{};
    final failures = <String>[];
    // The run outlives this view (_StateFetch), but not the event.
    bool current() => !c.closed && c.event?.id == event.id;
    final fetch = _stateFetches[c] = _StateFetch();
    _follow();
    setState(() {});
    try {
      await const MemberLookupBatch().run(
        players,
        lookup: lookup,
        isCurrent: current,
        onFound: (player, member) {
          found[player.id] = member.toJson();
          fetch.report('Looked up ${found.length} of $lookups…');
        },
        onFailure: (player, error, _) =>
            failures.add('${player.name}: ${plainMessage(error)}'),
      );
      var filled = 0;
      if (current()) {
        final before = _stateless(c.event!).map((p) => p.id).toSet();
        c.recordMemberships(event.id, found);
        filled = before
            .where((id) => c.event!.player(id).state.isNotEmpty)
            .length;
      }
      final remaining = current() ? _stateless(c.event!).length : 0;
      fetch.report(
        current()
            ? 'Saved $filled missing ${filled == 1 ? 'state' : 'states'}. '
                  '${remaining == 0 ? 'All player states are filled.' : '$remaining still missing; add a US Chess ID, retry the lookup, or enter the state manually.'}'
                  '${failures.isEmpty ? '' : '\n${failures.join('\n')}'}'
            : 'Event changed. Fetch again for the current roster.',
        finished: true,
      );
    } catch (error) {
      fetch.report(plainMessage(error), finished: true);
    }
  }

  void _fillStates(Event e) {
    final ids = _stateless(e).map((p) => p.id).toSet();
    try {
      controller.change(
        'Set state ${e.state} for ${ids.length} players',
        e.copy(
          players: [
            for (final p in e.players)
              ids.contains(p.id) ? p.copy(state: e.state) : p,
          ],
        ),
      );
    } catch (error) {
      showFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = controller.event!, all = ratingIssues(e);
    final fide = hasFideSection(e);
    final usChess = !fide || reportedSections(e).isNotEmpty;
    final awardsFirst = e.sections.any(
      (s) => s.rounds.isNotEmpty && s.prizes.list.isNotEmpty,
    );
    final issues = [
          for (final i in all)
            if (i.blocking) i,
        ],
        advice = [
          for (final i in all)
            if (!i.blocking) i,
        ];
    final awards = _Job(
      const ValueKey('jump-awards'),
      'Awards',
      awardsSummary(controller),
      awardsHeading,
    );
    final jobs = [
      if (awardsFirst) awards,
      if (usChess)
        _Job(
          const ValueKey('jump-us-chess'),
          'US Chess rating report',
          _reportSummary(issues.length, 'lastExport', 'DBF', e),
          usChessHeading,
          problems: issues.isNotEmpty,
        ),
      if (fide)
        () {
          final open = fideIssues(e).where((i) => i.blocking).length;
          return _Job(
            const ValueKey('jump-fide'),
            'FIDE rating report',
            _reportSummary(open, 'lastFideExport', 'TRF', e),
            fideHeading,
            problems: open > 0,
          );
        }(),
      if (!awardsFirst) awards,
    ];
    final page = SingleChildScrollView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(pageGutter, 16, pageGutter, 40),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Once play starts, who wins what is the end of the day's
              // first question; before then it is prize setup.
              if (awardsFirst) ...[_awards(), const SizedBox(height: 48)],
              // A FIDE-only event has no US Chess report to make.
              if (usChess) ...[
                _header(context, e, issues),
                if (issues.isNotEmpty || advice.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  _checks(context, e, issues, advice),
                ],
                const SizedBox(height: 32),
              ],
              if (fide && !usChess) ...[
                _fideReport(context, e),
                const SizedBox(height: 32),
              ],
              ReportDetails(
                key: detailsKey,
                controller: controller,
                onEditEvent: () => repair(
                  const ReportRepair(
                    'Edit event details',
                    ReportDestination.event,
                  ),
                ),
              ),
              if (usChess) ...[
                // The form above ends in the line kept for its Save.
                const SizedBox(height: 16),
                _sections(context, e),
              ],
              if (fide && usChess) ...[
                const SizedBox(height: 48),
                _fideReport(context, e),
              ],
              if (!awardsFirst) ...[const SizedBox(height: 32), _awards()],
              const SizedBox(height: 32),
              _afterUpload(context, e),
            ],
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Overview(jobs: jobs, onJump: _jump),
        Expanded(child: page),
      ],
    );
  }

  Widget _awards() => AwardsBoard(
    controller: controller,
    heading: awardsHeading,
    // The overview counts what is left to hand out.
    onHanded: () => setState(() {}),
  );

  /// Where a report stands: its problems, or whether its files are made and
  /// still say what the event says.
  String _reportSummary(int problems, String saved, String files, Event e) {
    if (problems > 0) return _toFix(problems);
    final last = controller.repository.readPreference(saved);
    return last == null
        ? 'Ready to generate'
        : last.split('|').last == '${e.revision}'
        ? '$files files saved'
        : 'Changed since the files were saved';
  }

  /// The files a report last made. Its two lines are there from the start,
  /// so making the files moves nothing below them.
  Widget _savedFiles(
    Event e,
    String saved,
    String files, {
    required bool ready,
  }) {
    final last = controller.repository.readPreference(saved);
    if (last == null && !ready) return const SizedBox.shrink();
    final style = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final text = last == null
        ? 'No $files files saved yet.'
        : '$files files saved to ${last.substring(0, last.lastIndexOf('|'))}\n'
              '${last.split('|').last == '${e.revision}' ? 'Includes the current event revision.' : 'Newer changes are not included. Save again to update the report.'}';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(context).scale(40),
        ),
        child: Semantics(
          liveRegion: true,
          child: SelectableText(text, style: style),
        ),
      ),
    );
  }

  /// What the page is for, whether it can happen yet, and the one action.
  Widget _header(BuildContext context, Event e, List<ReportIssue> issues) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final count = reportedSections(e).length;
    return Column(
      key: const ValueKey('rating-report'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  JobHeading(
                    'US Chess rating report',
                    focusNode: usChessHeading,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    issues.isEmpty
                        ? 'Ready to generate · ${count == 1 ? '1 section' : '$count sections'}'
                        : '${_toFix(issues.length)} before generating',
                    key: ValueKey(
                      issues.isEmpty ? 'rating-ready' : 'rating-blocked',
                    ),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Creates THEXPORT, TSEXPORT and TDEXPORT.DBF. Not yet tested with the US Chess upload site.',
                    style: muted,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 24),
            FilledButton.icon(
              key: const ValueKey('generate-dbf'),
              onPressed: issues.isEmpty ? () => exportRating(context) : null,
              icon: Icon(
                kIsWeb ? Icons.download_outlined : Icons.folder_outlined,
                size: 18,
              ),
              label: const Text('Generate DBF files'),
            ),
          ],
        ),
        _savedFiles(e, 'lastExport', 'DBF', ready: issues.isEmpty),
      ],
    );
  }

  /// Every problem beside the place that fixes it. Optional advice folds
  /// below so it never competes with what blocks the report.
  Widget _checks(
    BuildContext context,
    Event e,
    List<ReportIssue> issues,
    List<ReportIssue> advice,
  ) {
    final colors = Theme.of(context).colorScheme;
    final fix = MediaQuery.textScalerOf(context).scale(200);
    final stateless = _stateless(e);
    return _Sheet(
      key: const ValueKey('rating-checks'),
      children: [
        _ColumnHeader([
          const Expanded(child: Text('Problem')),
          const SizedBox(width: 12),
          SizedBox(width: fix, child: const Text('Fix')),
        ]),
        ..._issueRows(issues, fix),
        if (advice.isNotEmpty) ...[
          Semantics(
            button: true,
            expanded: showAdvice,
            child: InkWell(
              key: const PageStorageKey('rating-advice-details'),
              onTap: () => setState(() => showAdvice = !showAdvice),
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow.withValues(alpha: 0.5),
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: Row(
                  children: [
                    Icon(
                      showAdvice ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Optional · ${advice.length}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'US Chess accepts the report without these.',
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (showAdvice) ...[
            ..._issueRows(advice, fix),
            if (stateless.isNotEmpty)
              _Ruled(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (stateless.any((p) => p.memberId.isNotEmpty))
                          OutlinedButton.icon(
                            key: const ValueKey('fetch-states'),
                            onPressed: fetchingStates ? null : _fetchStates,
                            icon: const Icon(
                              Icons.cloud_download_outlined,
                              size: 18,
                            ),
                            label: Text(
                              fetchingStates
                                  ? 'Fetching states…'
                                  : 'Fetch missing states from US Chess',
                            ),
                          ),
                        if (usStates.contains(e.state))
                          OutlinedButton(
                            key: const ValueKey('fill-states'),
                            onPressed: fetchingStates
                                ? null
                                : () => _fillStates(e),
                            child: Text(
                              'Use ${e.state} for ${stateless.length} ${stateless.length == 1 ? 'player' : 'players'} without a state',
                            ),
                          ),
                      ],
                    ),
                    if (stateNotice != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Semantics(
                          liveRegion: true,
                          child: SelectableText(stateNotice!),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ],
    );
  }

  /// The problems under the place each is fixed in, so one trip there can
  /// clear them all. Only how they are shown: the list itself, which the
  /// tools read too, stays one entry per problem.
  List<Widget> _issueRows(List<ReportIssue> issues, double fixWidth) {
    final places = <String, List<ReportIssue>>{};
    for (final issue in issues) {
      places.putIfAbsent(_placeOf(issue), () => []).add(issue);
    }
    return [
      for (final MapEntry(key: place, value: found) in places.entries)
        _Ruled(
          key: ValueKey(('fix-place', place, found.first.blocking)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (place.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    place,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              for (final issue in found) _issueLine(issue, fixWidth),
            ],
          ),
        ),
    ];
  }

  /// One problem and its fixes: one or two sit in the Fix column; a fix per
  /// player wraps under the problem so long player lists stay readable.
  Widget _issueLine(ReportIssue issue, double fixWidth) {
    final inline = issue.repairs.length <= 2;
    // The buttons' padding hangs out, so their words line up with the words
    // above and beside them.
    final fixes = Transform.translate(
      offset: const Offset(-8, 0),
      child: Wrap(
        children: [
          for (final action in issue.repairs)
            TextButton(
              key: ValueKey(
                'repair-${action.destination.name}-${action.id}-${action.field}',
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 28),
                // The problem's own line height, so the two share a line.
                textStyle: buttonTextOf(
                  14,
                ).copyWith(height: DefaultTextStyle.of(context).style.height),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => repair(action),
              child: Text(_fixLabel(action)),
            ),
        ],
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(issue.message),
              ),
              if (!inline) fixes,
            ],
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(width: fixWidth, child: inline ? fixes : null),
      ],
    );
  }

  /// The sections the files will contain, and how US Chess will rate each.
  Widget _sections(BuildContext context, Event e) {
    final colors = Theme.of(context).colorScheme;
    final sections = reportedSections(e);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    Widget cells(List<Widget> c) => Row(children: c);
    List<Widget> columns(
      Widget name,
      Widget players,
      Widget rounds,
      Widget control,
      Widget rated,
    ) => [
      Expanded(child: name),
      SizedBox(width: 72 * scale, child: players),
      SizedBox(width: 72 * scale, child: rounds),
      const SizedBox(width: 16),
      SizedBox(width: 150 * scale, child: control),
      SizedBox(width: 190 * scale, child: rated),
    ];
    return Column(
      key: const ValueKey('rating-summary'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sections in the report',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: constraints.maxWidth < 640 * scale
                  ? 640 * scale
                  : constraints.maxWidth,
              child: _Sheet(
                children: [
                  _ColumnHeader(
                    columns(
                      const Text('Section'),
                      const Text('Players', textAlign: TextAlign.right),
                      const Text('Rounds', textAlign: TextAlign.right),
                      const Text('Time control'),
                      const Text('Rated as'),
                    ),
                  ),
                  if (sections.isEmpty)
                    _Ruled(
                      child: Text(
                        'No sections with players yet.',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  for (final s in sections)
                    _Ruled(
                      child: cells(() {
                        final control = s.effectiveTimeControl(e);
                        String shown = control.isEmpty ? 'None' : control;
                        String rated;
                        bool ratable = true;
                        try {
                          final tc = TimeControl.parse(control);
                          // As it goes into the report: a control with no
                          // delay stated carries the standard delay.
                          shown = tc.uscfText;
                          ratable = tc.category != null;
                          rated = ratable
                              ? '${tc.category!.label} · ${tc.reported.totalMinutes} min'
                              : 'Not ratable';
                        } on TournamentException {
                          ratable = false;
                          rated = 'Not recognized';
                        }
                        return columns(
                          Text(
                            s.name,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          Text(
                            '${s.players.toSet().length}',
                            textAlign: TextAlign.right,
                            style: tabular,
                          ),
                          Text(
                            '${reportedRounds(s)}',
                            textAlign: TextAlign.right,
                            style: tabular,
                          ),
                          Text(shown, style: tabular),
                          Text(
                            rated,
                            style: ratable
                                ? null
                                : TextStyle(
                                    color: colors.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                          ),
                        );
                      }()),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The FIDE report: one TRF26 file per FIDE-rated section, its checks
  /// beside their fixes, and how FIDE will rate each section. Its own
  /// region, so it has its own filled action.
  Widget _fideReport(BuildContext context, Event e) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final all = fideIssues(e);
    final issues = [
      for (final i in all)
        if (i.blocking) i,
    ];
    final advice = [
      for (final i in all)
        if (!i.blocking) i,
    ];
    final sections = fideSections(e);
    final fix = MediaQuery.textScalerOf(context).scale(200);
    final dual = sections.any((s) => !s.unrated);
    return Column(
      key: const ValueKey('fide-report'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  JobHeading('FIDE rating report', focusNode: fideHeading),
                  const SizedBox(height: 4),
                  Text(
                    issues.isEmpty
                        ? 'Ready to generate · ${sections.length == 1 ? '1 file' : '${sections.length} files'}'
                        : '${_toFix(issues.length)} before generating',
                    key: ValueKey(
                      issues.isEmpty ? 'fide-ready' : 'fide-blocked',
                    ),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dual
                        ? 'One TRF file per FIDE-rated section, for FIDE\'s rating server. US Chess does not accept TRF files (see Help). Not yet tested with FIDE.'
                        : 'One TRF file per FIDE-rated section, for your federation\'s rating officer. Not yet tested with FIDE.',
                    style: muted,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 24),
            FilledButton.icon(
              key: const ValueKey('generate-trf'),
              onPressed: issues.isEmpty ? () => exportFide(context) : null,
              icon: Icon(
                kIsWeb ? Icons.download_outlined : Icons.folder_outlined,
                size: 18,
              ),
              label: const Text('Generate TRF files'),
            ),
          ],
        ),
        _savedFiles(e, 'lastFideExport', 'TRF', ready: issues.isEmpty),
        if (issues.isNotEmpty || advice.isNotEmpty) ...[
          const SizedBox(height: 20),
          _Sheet(
            key: const ValueKey('fide-checks'),
            children: [
              _ColumnHeader([
                const Expanded(child: Text('Problem')),
                const SizedBox(width: 12),
                SizedBox(width: fix, child: const Text('Fix')),
              ]),
              ..._issueRows(issues, fix),
              if (advice.isNotEmpty)
                Semantics(
                  button: true,
                  expanded: showFideAdvice,
                  child: InkWell(
                    key: const ValueKey('fide-advice-details'),
                    onTap: () =>
                        setState(() => showFideAdvice = !showFideAdvice),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow.withValues(
                          alpha: 0.5,
                        ),
                        border: Border(
                          top: BorderSide(color: colors.outlineVariant),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            showFideAdvice
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Optional · ${advice.length}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'The files can be made without these; FIDE may ask for them.',
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (showFideAdvice) ..._issueRows(advice, fix),
            ],
          ),
        ],
        const SizedBox(height: 32),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Sections in the FIDE report',
              style: theme.textTheme.titleMedium,
            ),
            TextButton(
              key: const ValueKey('report-fide-ratings'),
              onPressed: () => showFideList(context, controller),
              child: const Text('Update FIDE ratings…'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _Sheet(
          key: const ValueKey('fide-summary'),
          children: [
            _ColumnHeader(const [
              Expanded(child: Text('Section')),
              SizedBox(width: 12),
              Expanded(child: Text('Rated by')),
              SizedBox(width: 12),
              Expanded(child: Text('FIDE list')),
              SizedBox(width: 12),
              Expanded(child: Text('Pairings')),
            ]),
            for (final s in sections)
              _Ruled(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.name,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(RatedBy.of(s).label)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: switch (sectionFideCategory(e, s)) {
                        final category? => Text(category.label),
                        null => Text(
                          '${s.effectiveTimeControl(e)} is not FIDE rated',
                          style: TextStyle(
                            color: colors.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      },
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        pairingFormat(s) == Format.swiss
                            ? 'FIDE Dutch'
                            : pairingFormat(s).label,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Keeping the event safe, and recording the upload once it is done.
  Widget _afterUpload(BuildContext context, Event e) {
    final colors = Theme.of(context).colorScheme;
    final backup = controller.repository
        .readPreference('lastBackup')
        ?.split('|');
    final revision = backup == null ? null : int.tryParse(backup.first);
    final state =
        controller.backupWarning ??
        (revision == null
            ? 'No backup recorded'
            : revision == e.revision
            ? 'Up to date'
            : 'Older · newer changes are not included');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Backup & submission',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Backup: $state',
              key: const ValueKey('backup-state'),
              style: controller.backupWarning == null
                  ? null
                  : TextStyle(color: colors.error),
            ),
            if (widget.onBackups != null)
              OutlinedButton(
                onPressed: widget.onBackups,
                child: const Text('Backups'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        SubmissionNotes(controller: controller),
        Text('Before round 1', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('print-conditions'),
            onPressed: () => showPrint(
              context,
              controller.event!,
              kind: ReportKind.conditions,
            ),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Event conditions sheet'),
          ),
        ),
      ],
    );
  }
}

/// "1 problem to fix", "6 problems to fix".
String _toFix(int problems) =>
    '$problems ${problems == 1 ? 'problem' : 'problems'} to fix';

/// The place a problem is fixed in, as the app names it; empty when no one
/// place does.
String _placeOf(ReportIssue issue) =>
    switch (issue.repairs.firstOrNull?.destination) {
      ReportDestination.event => 'Event details',
      ReportDestination.report => 'Report details',
      ReportDestination.player || ReportDestination.players => 'Players',
      ReportDestination.section => 'Section settings',
      ReportDestination.results => 'Results',
      null => '',
    };

/// What a fix's link says. Several problems can be fixed in one place, so
/// each link names the field its cursor lands in and not the place again.
String _fixLabel(ReportRepair fix) => switch ((fix.destination, fix.field)) {
  (ReportDestination.event, 'name') => 'Edit event name',
  (ReportDestination.event, 'td') => 'Edit chief TD ID',
  (ReportDestination.event, 'atd') => 'Edit assistant TD ID',
  (ReportDestination.event, 'otherTds') => 'Edit other TD IDs',
  (ReportDestination.event, 'affiliate') => 'Edit affiliate ID',
  (ReportDestination.event, 'date') => 'Edit dates',
  (ReportDestination.event, 'time') => 'Edit time control',
  (ReportDestination.event, 'chiefArbiter') => 'Edit chief arbiter',
  (ReportDestination.event, 'deputies') => 'Edit deputy arbiters',
  (ReportDestination.event, 'federation') => 'Edit federation',
  (ReportDestination.report, 'city') => 'Edit city',
  (ReportDestination.report, 'state') => 'Edit state',
  (ReportDestination.report, 'zip') => 'Edit ZIP code',
  (ReportDestination.report, 'level') => 'Choose event type',
  _ => fix.label,
};

/// One of the page's jobs, as its overview shows it.
class _Job {
  const _Job(
    this.key,
    this.name,
    this.status,
    this.heading, {
    this.problems = false,
  });
  final Key key;
  final String name, status;
  final FocusNode heading;

  /// Whether something must be fixed before the job can be done.
  final bool problems;
}

/// The page's jobs side by side, each saying where it stands and jumping to
/// it. It stays above the page as that scrolls, so a report with problems
/// is never out of sight below the awards.
class _Overview extends StatelessWidget {
  const _Overview({required this.jobs, required this.onJump});
  final List<_Job> jobs;
  final ValueChanged<FocusNode> onJump;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    Widget button(_Job job, {required bool wide}) {
      final name = Text(
        job.name,
        style: const TextStyle(fontWeight: FontWeight.w600),
      );
      final status = Row(
        mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (job.problems) ...[
            Icon(Icons.error_outline, size: 16, color: attentionColor(colors)),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              job.status,
              style: TextStyle(
                fontSize: 13,
                fontWeight: job.problems ? FontWeight.w600 : FontWeight.w400,
                color: job.problems
                    ? attentionColor(colors)
                    : colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
      return OutlinedButton(
        key: job.key,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        ),
        onPressed: () => onJump(job.heading),
        child: Row(
          children: [
            Expanded(
              child: wide
                  ? Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [name, status],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [name, status],
                    ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.arrow_downward,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      );
    }

    return Padding(
      key: const ValueKey('export-overview'),
      padding: const EdgeInsets.fromLTRB(pageGutter, 16, pageGutter, 8),
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: LayoutBuilder(
            builder: (context, box) {
              // Too narrow to stand side by side, the jobs take a line each.
              final stacked = box.maxWidth / jobs.length < 210 * scale;
              return stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, job) in jobs.indexed) ...[
                          if (i > 0) const SizedBox(height: 4),
                          button(job, wide: true),
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        for (final (i, job) in jobs.indexed) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(child: button(job, wide: false)),
                        ],
                      ],
                    );
            },
          ),
        ),
      ),
    );
  }
}

/// A white ruled sheet, like the Players and Pairings tables.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.children, super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// The shelf column header shared by every table in the app.
class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader(this.cells);
  final List<Widget> cells;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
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
        child: Row(children: cells),
      ),
    );
  }
}

/// A table row with the half-strength hairline rule above it.
class _Ruled extends StatelessWidget {
  const _Ruled({required this.child, this.first = false, super.key});
  final Widget child;
  final bool first;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      alignment: Alignment.centerLeft,
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
      child: child,
    );
  }
}

/// A label and its value in a two-column table.
class _Pair extends StatelessWidget {
  const _Pair(this.label, this.value);
  final String label;
  final Widget value;
  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Row(
      children: [
        SizedBox(
          width: 120 * scale,
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: value),
      ],
    );
  }
}

/// Save and Discard for a form on the page, with what is not saved yet or
/// what is wrong beside them. The line is there before anything is typed,
/// so nothing under the form moves when the first letter goes in.
class _SaveSlot extends StatelessWidget {
  const _SaveSlot({
    required this.draft,
    required this.error,
    required this.onSave,
    required this.onDiscard,
  });
  final FormDraft draft;
  final String? error;
  final VoidCallback onSave, onDiscard;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      // The words go under the buttons where the line cannot hold both.
      final twoLines = box.maxWidth < scaler.scale(540);
      return Container(
        constraints: BoxConstraints(
          minHeight:
              8 +
              scaler.scale(controlHeight) +
              (twoLines ? 16 + scaler.scale(20) : 0),
        ),
        padding: const EdgeInsets.only(top: 8),
        alignment: Alignment.topLeft,
        child: _line(context),
      );
    },
  );

  Widget _line(BuildContext context) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (draft.dirty) ...[
        FilledButton(onPressed: onSave, child: const Text('Save')),
        TextButton(onPressed: onDiscard, child: const Text('Discard draft')),
      ],
      // As much room above as it keeps below, to sit level with Save.
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: DraftStatus(
          draft: draft,
          pending: 'Not saved yet · saves when you leave this page',
        ),
      ),
      if (error case final problem?)
        Text(
          problem,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );
}

/// Where the event was held and its type, saved with the event. Edits save on
/// Enter or Save, like the event panel.
class ReportDetails extends StatefulWidget {
  const ReportDetails({required this.controller, this.onEditEvent, super.key});
  final TournamentController controller;
  final VoidCallback? onEditEvent;
  @override
  State<ReportDetails> createState() => ReportDetailsState();
}

class ReportDetailsState extends State<ReportDetails> with SavesOnLeave {
  static const _fields = [
    ('city', 'City', 200.0),
    ('state', 'State', 90.0),
    ('zip', 'ZIP code', 130.0),
  ];
  final text = {for (final f in _fields) f.$1: TextEditingController()};
  String? error;
  late FormDraft draft;
  final fieldFocus = <String, FocusNode>{};
  TournamentController get c => widget.controller;
  bool get dirty => draft.dirty;

  /// Whether the event has a US Chess report at all (any section US Chess
  /// rated, or no sections yet).
  bool get usChess =>
      c.event!.sections.isEmpty || reportedSections(c.event!).isNotEmpty;
  Map<String, String> get stored {
    final e = c.event!;
    return {'city': e.city, 'state': e.state, 'zip': e.zip};
  }

  void load() {
    final shown = stored;
    for (final e in text.entries) {
      e.value.text = shown[e.key]!;
    }
    error = null;
  }

  @override
  void initState() {
    super.initState();
    load();
    draft = FormDraft(c.workspaceState, 'draft-report-details', text, stored);
  }

  @override
  void didUpdateWidget(ReportDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    draft.reconcile(stored);
  }

  @override
  void dispose() {
    draft.dispose();
    for (final node in fieldFocus.values) {
      node.dispose();
    }
    for (final t in text.values) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  bool get unsaved => c.event != null && draft.dirty;

  @override
  bool saveEdit() {
    final revision = c.event!.revision;
    if (!commit()) {
      focusField(_fields.first.$1);
      return false;
    }
    if (c.event!.revision != revision) {
      showUndoNotice(context, c, 'Saved the report details.');
    }
    return true;
  }

  bool commit() {
    try {
      final v = draft.prepareSave(
        stored,
        labels: {for (final field in _fields) field.$1: field.$2},
      );
      if (!draft.dirty) return true;
      c.change(
        'Edit report details',
        c.event!.copy(
          city: v['city']!.trim(),
          state: v['state']!.trim().toUpperCase(),
          zip: v['zip']!.trim(),
        ),
      );
      draft.reset(stored);
      setState(load);
      return true;
    } catch (e) {
      setState(() => error = plainMessage(e));
      return false;
    }
  }

  void setLevel(String? level) {
    if (level == null || !commit()) return;
    try {
      c.change('Edit event type', c.event!.copy(level: level));
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  void focusField(String field) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = fieldFocus[field];
      node?.requestFocus();
      if (node?.context case final target?) {
        Scrollable.ensureVisible(target, alignment: 0.25);
      }
    });
  }

  @override
  @override
  Widget build(BuildContext context) {
    final e = c.event!, colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    Widget id(String value) => value.isEmpty
        ? Text('Not entered', style: muted)
        : Text(value, style: const TextStyle(fontFamily: 'SourceCodePro'));
    return Column(
      key: const ValueKey('report-details'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Report details',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (widget.onEditEvent != null)
              TextButton(
                key: const ValueKey('report-edit-event'),
                onPressed: widget.onEditEvent,
                child: const Text('Edit event details'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        _Sheet(
          children: [
            _Ruled(first: true, child: _Pair('Event', Text(e.name))),
            _Ruled(
              child: _Pair(
                'Dates',
                Text(
                  e.endDate.isEmpty || e.endDate == e.date
                      ? e.date
                      : '${e.date} to ${e.endDate}',
                ),
              ),
            ),
            // A FIDE-only event has no US Chess officials or affiliate.
            if (usChess) ...[
              _Ruled(child: _Pair('Chief TD', id(e.tdId))),
              if (e.assistantTdId.isNotEmpty)
                _Ruled(child: _Pair('Assistant TD', id(e.assistantTdId))),
              _Ruled(child: _Pair('Affiliate', id(e.affiliateId))),
            ] else if (e.fide.chiefArbiter.name.isNotEmpty)
              _Ruled(
                child: _Pair('Chief arbiter', Text(e.fide.chiefArbiter.name)),
              ),
            _Ruled(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: _Pair(
                  'Site',
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (key, label, width) in _fields)
                        if (usChess || key == 'city')
                          SizedBox(
                            width: width,
                            child: TextField(
                              key: ValueKey('report-$key'),
                              controller: text[key],
                              focusNode: fieldFocus.putIfAbsent(
                                key,
                                () => FocusNode(debugLabel: key),
                              ),
                              textCapitalization: key == 'state'
                                  ? TextCapitalization.characters
                                  : TextCapitalization.words,
                              decoration: InputDecoration(labelText: label),
                              onChanged: (_) => setState(() {}),
                              onEditingComplete: keepCursor,
                              onSubmitted: (_) => commit(),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
            if (usChess)
              _Ruled(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: _Pair(
                    'Event type',
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Semantics(
                        label: 'Event type',
                        child: SizedBox(
                          width: 300,
                          child: PlainSelect<String?>(
                            key: ValueKey('report-level-${e.level}'),
                            focusNode: fieldFocus.putIfAbsent(
                              'level',
                              () => FocusNode(debugLabel: 'event type'),
                            ),
                            value: sectionLevels.containsKey(e.level)
                                ? e.level
                                : null,
                            options: [
                              for (final MapEntry(:key, :value)
                                  in sectionLevels.entries)
                                SelectOption(key, value),
                            ],
                            onChanged: setLevel,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        _SaveSlot(
          draft: draft,
          error: error,
          onSave: commit,
          onDiscard: () {
            draft.reset(stored);
            setState(load);
          },
        ),
      ],
    );
  }
}

/// When the report was uploaded, its reference number and corrections.
/// Typed in place; Save applies it and navigation preserves the draft.
class SubmissionNotes extends StatefulWidget {
  const SubmissionNotes({required this.controller, super.key});
  final TournamentController controller;
  @override
  State<SubmissionNotes> createState() => _SubmissionNotesState();
}

class _SubmissionNotesState extends State<SubmissionNotes> with SavesOnLeave {
  late final text = TextEditingController(
    text: widget.controller.event!.submission,
  );
  final focus = FocusNode(debugLabel: 'submission notes');
  String? error;
  late FormDraft draft;
  bool get dirty => draft.dirty;
  Map<String, String> get stored => {
    'notes': widget.controller.event!.submission,
  };

  @override
  void initState() {
    super.initState();
    draft = FormDraft(widget.controller.workspaceState, 'draft-submission', {
      'notes': text,
    }, stored);
  }

  @override
  void didUpdateWidget(SubmissionNotes oldWidget) {
    super.didUpdateWidget(oldWidget);
    draft.reconcile(stored);
  }

  @override
  void dispose() {
    draft.dispose();
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  bool get unsaved => widget.controller.event != null && draft.dirty;

  @override
  bool saveEdit() {
    if (!save()) {
      focus.requestFocus();
      return false;
    }
    showUndoNotice(context, widget.controller, 'Saved the submission notes.');
    return true;
  }

  bool save() {
    try {
      final values = draft.prepareSave(
        stored,
        labels: {'notes': 'Submission notes'},
      );
      if (!draft.dirty) return true;
      widget.controller.change(
        'Update submission record',
        widget.controller.event!.copy(submission: values['notes']),
      );
      draft.reset(stored);
      setState(() => error = null);
      return true;
    } catch (e) {
      setState(() => error = plainMessage(e));
      return false;
    }
  }

  @override
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: TextField(
            key: const ValueKey('submission-notes'),
            controller: text,
            focusNode: focus,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: 'Submission notes',
              alignLabelWithHint: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'When you uploaded the report, its reference number, and any corrections.',
          style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
        ),
        _SaveSlot(
          draft: draft,
          error: error,
          onSave: save,
          onDiscard: () => setState(() {
            draft.reset(stored);
            error = null;
          }),
        ),
      ],
    );
  }
}
