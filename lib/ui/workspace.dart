import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/diagnostics.dart';
import '../application/member_lookup.dart';
import '../application/tournament_controller.dart';
import '../domain/announcement.dart';
import '../domain/model.dart';
import '../infrastructure/member_directory.dart';
import '../infrastructure/remembered_printing.dart';
import '../infrastructure/reports.dart' show ReportKind;
import '../infrastructure/roster_import.dart' show ImportRow;
import '../infrastructure/scoreboard.dart';
import '../infrastructure/sqlite_event_repository.dart';
import 'dialogs.dart';
import 'check_panel.dart';
import 'event_panel.dart';
import 'help_panel.dart';
import 'history_panel.dart';
import 'keyboard_help.dart';
import 'live_results.dart';
import 'notes_panel.dart';
import 'pairing_review.dart';
import 'panels.dart';
import 'players_view.dart';
import 'quad_pairings_panel.dart';
import 'rating_refresh.dart';
import 'reports_view.dart';
import 'results_view.dart';
import 'rulings_panel.dart';
import 'scoreboard_panel.dart';
import 'section_tabs.dart';
import 'selection_keys.dart';
import 'setup_panel.dart';
import 'side_game_panel.dart';
import 'side_panel.dart';
import 'update_panels.dart';
import 'workspace_actions.dart';
import 'workspace_pages.dart';
import 'workspace_status.dart';
import 'workspace_toolbar.dart';

export 'workspace_pages.dart' show TaskView, postState;

class Workspace extends StatefulWidget {
  const Workspace({
    required this.controller,
    required this.path,
    required this.onClose,
    required this.onTheme,
    this.onOpenCopy,
    this.storage,
    this.ratingLookup,
    this.rosterLoader,
    this.announcementLoader,
    this.resultsLoader,
    this.printing,
    super.key,
  });
  final TournamentController controller;
  final String path;
  final VoidCallback onClose, onTheme;

  /// Carries on in a copy just saved, when the event's own file has gone.
  final ValueChanged<String>? onOpenCopy;

  /// Tells when a save has reached the browser's storage or been refused;
  /// null where saving is finished when it returns.
  final Listenable? storage;
  final MemberLookup? ratingLookup;
  final Future<List<ImportRow>> Function(String)? rosterLoader;

  /// Reads what a club's event page announces; tests pass their own.
  final Future<Announcement?> Function(String)? announcementLoader;

  /// Reads the club website's results page; tests pass their own.
  final PostedResultsLoader? resultsLoader;

  /// The printing service for direct prints; tests pass their own.
  final RememberedPrinting? printing;
  @override
  State<Workspace> createState() => WorkspaceState();
}

class WorkspaceState extends State<Workspace> {
  String? sectionId;
  TaskView view = TaskView.players;
  bool pairing = false;
  bool historyOpen = false;

  /// The Undo or Redo step History was opened to review, if any, and how
  /// many have been.
  (int node, int time)? historyReview;
  int _reviews = 0;

  /// Whether the director opened History just now, rather than finding it
  /// open with the event.
  bool historyAsked = false;

  /// Event details, backups and copies, docked at the right.
  bool eventOpen = false;

  /// The scoreboard, made when its panel first opens. It keeps serving
  /// while the panel is closed and stops with the event.
  Scoreboard? scoreboard;
  final sectionScroll = ScrollController();
  (Size, double)? sectionViewport;
  final workspaceFocus = FocusNode(debugLabel: 'workspace');
  final sectionKeys = <String, GlobalKey>{};
  final eventPanel = GlobalKey<EventPanelState>();

  /// New sections, section settings, combine and print, docked at the right.
  late final dock = DockController(tournament: c)..onExport = finish;
  final resultsKeys = <String, GlobalKey<ResultsViewState>>{};
  late final ratingRefresh = RatingRefresh(
    c,
    lookup: widget.ratingLookup ?? fetchMember,
  );

  /// Results from the club website, entered as they come in on any page.
  late final liveResults = LiveResults(
    c,
    loader: widget.resultsLoader,
    // Pairings being made must not find the event changed under them.
    hold: () => pairing || c.pairingUnderWay,
    onTaken: (message) {
      if (mounted) showUndoNotice(context, c, message);
    },
  );
  Timer? clock;

  /// Whether a draft or workspace setting could not be written. Drafts are
  /// written on every keystroke and scroll, so the workspace listens for
  /// this one fact rather than rebuilding on each write.
  late final stateFailed = ValueNotifier(c.workspaceState.failures.isNotEmpty);

  /// Takes "Sent to …" off the status line a while after the print.
  Timer? printNoticeTimer;
  TournamentController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    _seen = c.event?.revision;
    c.addListener(eventChanged);
    FocusManager.instance.addListener(keepShortcuts);
    ratingRefresh.addListener(ratingsChanged);
    c.workspaceState.addListener(stateChanged);
    dock.addListener(dockChanged);
    dock.printStatus.addListener(printStatusChanged);
    final saved = c.workspaceState.read('view');
    if (saved != null) {
      final fields = saved.split('|');
      if (fields.length == 2) {
        sectionId = fields[0].isEmpty ? null : fields[0];
        view =
            TaskView.values.where((v) => v.name == fields[1]).firstOrNull ??
            TaskView.players;
      }
    }
    historyOpen = c.workspaceState.read('historyPanel') == 'open';
    if (historyOpen) dock.claim('history');
    liveResults.resume();
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => minutes++);
    });
  }

  // New settings from the app, or new code while developing, reach every
  // region.
  @override
  void didUpdateWidget(Workspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    _kept.clear();
  }

  @override
  void reassemble() {
    super.reassemble();
    _kept.clear();
  }

  @override
  void dispose() {
    scoreboard?.dispose();
    clock?.cancel();
    printNoticeTimer?.cancel();
    liveResults.dispose();
    ratingRefresh
      ..removeListener(ratingsChanged)
      ..dispose();
    sectionScroll.dispose();
    FocusManager.instance.removeListener(keepShortcuts);
    workspaceFocus.dispose();
    _saveCopy.dispose();
    c.removeListener(eventChanged);
    c.workspaceState.removeListener(stateChanged);
    dock.printStatus.removeListener(printStatusChanged);
    dock
      ..removeListener(dockChanged)
      ..dispose();
    stateFailed.dispose();
    super.dispose();
  }

  /// Focus falls to the window when the control holding it goes, as a
  /// swapped player's name does. The workspace takes it then, so Ctrl+Z and
  /// the other shortcuts always work.
  void keepShortcuts() {
    final primary = FocusManager.instance.primaryFocus;
    final state = WidgetsBinding.instance.lifecycleState;
    // While another program has the keyboard, what had it here waits to
    // get it back.
    if (state != null && state != AppLifecycleState.resumed) return;
    if (mounted &&
        primary != null &&
        primary != workspaceFocus &&
        workspaceFocus.canRequestFocus &&
        workspaceFocus.ancestors.contains(primary)) {
      workspaceFocus.requestFocus();
    }
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  /// How often the controller has announced a change, and the minutes the
  /// clock has counted: what a region that reads the controller or the time
  /// was last built for.
  int announced = 0, minutes = 0;

  /// The revision last shown.
  int? _seen;

  /// Each region as last built, with what it was built from. Flutter leaves
  /// a region alone when it is handed the same widget again, so a change
  /// redraws only the regions that show it: a typed result leaves the top
  /// bar alone, and a panel opening leaves the tabs.
  final _kept = <String, (Object, Widget)>{};

  /// [region] as [build] makes it, or as kept while [from] is unchanged.
  /// [from] is a record of everything the region shows: a region drawn from
  /// something left out of it would go stale.
  Widget keep(String region, Object from, Widget Function() build) {
    final last = _kept[region];
    if (last != null && last.$1 == from) return last.$2;
    final built = build();
    _kept[region] = (from, built);
    return built;
  }

  /// The event changed, or a backup ran or failed.
  void eventChanged() {
    final revision = c.event?.revision;
    if (revision != _seen) {
      if (mounted) changeSaved(context);
      // There is more to lose than when leaving was last refused.
      _refused = false;
    }
    _seen = revision;
    _backupRead = false;
    announced++;
    refresh();
  }

  void stateChanged() =>
      stateFailed.value = c.workspaceState.failures.isNotEmpty;

  void printStatusChanged() {
    printNoticeTimer?.cancel();
    final status = dock.printStatus.value;
    if (status == null || status.sending) return;
    printNoticeTimer = Timer(const Duration(seconds: 10), () {
      if (identical(dock.printStatus.value, status)) dock.reportPrint(null);
    });
  }

  Future<void> startRatingRefresh() async {
    if (!dock.close()) return;
    if (!pickSection(null, next: TaskView.players)) return;
    if (ratingRefresh.active) return;
    if (c.event!.players.isEmpty) return;
    final category = await readRatingCategory();
    if (!mounted || ratingRefresh.active) return;
    await ratingRefresh.fetch(ratingCategory: category);
  }

  /// Shows another page. False, staying put, when the open panel holds an
  /// edit it could not save and so stays open on the problem.
  bool go(TaskView next) {
    if (view != next && !dock.close()) return false;
    setState(() {
      view = next;
    });
    remember();
    // The strip has more beside its tabs on one page than on another.
    revealSection();
    return true;
  }

  /// Shows another section (null for all), and [next]'s page if given.
  /// False, staying put, when the open panel would not close; see [go].
  bool pickSection(String? id, {TaskView? next}) {
    if ((id != sectionId || (next != null && next != view)) && !dock.close()) {
      return false;
    }
    setState(() {
      sectionId = id;
      if (next != null) view = next;
    });
    remember();
    revealSection();
    return true;
  }

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  /// Shows the section tab at [index] from the left, All sections being 0;
  /// nothing when there is no such tab, or no tabs on this page.
  void pickNth(int index) {
    final sections = c.event!.sections;
    if (view == TaskView.reports || index > sections.length) return;
    pickSection(index == 0 ? null : sections[index - 1].id);
  }

  void revealSection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || sectionId == null) return;
      final target = sectionKeys[sectionId]?.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  void remember() {
    c.workspaceState.write('view', '${sectionId ?? ''}|${view.name}');
  }

  /// Asks the Players view to open (or close) its New section panel, where
  /// ticked rows choose who goes in.
  bool newSectionRequested = false;

  void newSection() {
    sectionFrom = view;
    if (view != TaskView.players && !go(TaskView.players)) return;
    setState(() => newSectionRequested = true);
  }

  /// The page New section was asked for on, where its sections then show.
  TaskView sectionFrom = TaskView.players;

  void sectionsCreated(List<String> ids) {
    pickSection(ids.length == 1 ? ids.single : null, next: sectionFrom);
    sectionFrom = TaskView.players;
  }

  void refreshRoster() {
    final had = {for (final s in c.event!.sections) s.id};
    dock.show(
      'web-roster',
      WebRosterPanel(
        controller: c,
        loader: widget.rosterLoader,
        announcementLoader: widget.announcementLoader,
        onClose: dock.close,
        onImported: (refreshRatings) async {
          dock.close();
          final started = c.event!.sections.any((s) => !had.contains(s.id));
          if (!refreshRatings) return afterImport(started);
          // The ratings are reviewed first: the sections are checked
          // against them. Set up follows when that review closes.
          ratingRefresh.discard();
          setUpAfterRatings = started ? 2 : 1;
          await startRatingRefresh();
          if (mounted && setUpAfterRatings > 0 && !ratingRefresh.active) {
            setUpAfterRatings = 0;
            afterImport(started);
          }
        },
      ),
    );
  }

  /// Set up waits for the rating review an import started: 1 when it does,
  /// 2 when the import also started sections, 0 otherwise.
  int setUpAfterRatings = 0;
  bool ratingsWereActive = false;

  void ratingsChanged() {
    final active = ratingRefresh.active;
    if (ratingsWereActive && !active && setUpAfterRatings > 0) {
      final started = setUpAfterRatings == 2;
      setUpAfterRatings = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) afterImport(started);
      });
    }
    ratingsWereActive = active;
    refresh();
  }

  /// The step after an import. Sections it [started], or any still waiting
  /// for their rounds, open Set up; a roster with no sections at all opens
  /// New section. A refresh that only added players opens nothing.
  void afterImport(bool started) {
    final e = c.event;
    if (e == null || e.players.isEmpty) return;
    if (started || e.sections.any((s) => s.roundsUnset)) {
      setUp();
    } else if (e.sections.isEmpty) {
      newSection();
    }
  }

  /// Every section's format and rounds, the time control and the play-up
  /// rule, docked at the right.
  void setUp() {
    if (view != TaskView.players && !go(TaskView.players)) return;
    dock.show(
      'set-up',
      SetupPanel(
        controller: c,
        onClose: dock.close,
        onNotes: registrationNotes,
        onCombine: () => dock.show(
          'combine-event',
          CombinePanel(
            key: const ValueKey('combine-event'),
            controller: c,
            // Combining is a step inside Set up, which comes back after.
            onClose: setUp,
            onCombined: (_) => setUp(),
          ),
        ),
      ),
    );
  }

  /// The notes entrants left on the registration list, with their byes.
  void registrationNotes() {
    if (view != TaskView.players && !go(TaskView.players)) return;
    dock.show(
      'notes',
      NotesPanel(controller: c, onClose: dock.close, onSetUp: setUp),
    );
  }

  /// Finish & export, and a panel's way to Export: from its top, where each
  /// job says where it stands, and not where it was last read, as its own tab
  /// opens it.
  void finish() {
    if (go(TaskView.reports)) {
      c.workspaceState.writeMap(reportsPlaceKey, {'scroll': 0});
    }
  }

  /// Without [id] the game goes into the event's side games, which start
  /// with their first game.
  void pairSideGame([String? id]) => dock.show(
    'side-game',
    SideGamePanel(
      controller: c,
      sectionId: id,
      onClose: dock.close,
      onPaired: (id) {
        dock.close();
        pickSection(id, next: TaskView.results);
      },
    ),
  );

  void editQuadPairings() => dock.show(
    'quad-pairings',
    QuadPairingsPanel(
      key: UniqueKey(),
      controller: c,
      sectionId: sectionId,
      onClose: dock.close,
    ),
  );

  void removeSection(String id) {
    try {
      final gone = c.event!.sections.where((s) => s.id == id).firstOrNull;
      c.removeSection(id);
      if (sectionId == id) pickSection(null);
      if (gone == null) return;
      final loose = gone.players
          .where((id) => !c.event!.player(id).withdrawn)
          .length;
      showUndoNotice(
        context,
        c,
        'Deleted ${gone.name}.'
        '${loose == 0 ? '' : ' ${counted(loose, 'player')} ${loose == 1 ? 'is' : 'are'} in no section.'}',
      );
    } catch (e) {
      showFailure(context, e);
    }
  }

  /// Creates the next round's pairings for the section chosen, or for every
  /// section that is ready with All sections chosen. Anything worth
  /// checking stays on screen until dismissed.
  Future<void> pair() async {
    // Rounds or a time control typed in Set up and not saved yet are meant
    // for these pairings.
    if (pairing || !dock.canLeave()) return;
    final only = c.event!.sections.where((s) => s.id == sectionId).firstOrNull;
    setState(() => pairing = true);
    try {
      // Proposed and posted as one, so no website result lands between.
      final batch = await c.whilePairing(() async {
        final batch = await c.propose(sectionId: only?.id, onlyReady: true);
        if (!mounted) return null;
        if (batch.rounds.isEmpty) {
          throw TournamentException(
            batch.issues.values.join('\n').isNotEmpty
                ? batch.issues.values.join('\n')
                : only == null
                ? 'No section is ready for another round.'
                : '${only.name} is not ready for another round.',
          );
        }
        // The pairings go up straight away; anything worth checking is
        // fixed afterwards with Edit pairings or Undo. If the event changed
        // while pairing, the controller says so.
        c.post(batch);
        return batch;
      });
      if (batch == null || !mounted) return;
      setState(() => postNotes = postReviewNotes(c.event!, batch));
      if (sectionId == null || batch.rounds.containsKey(sectionId)) {
        // The section just paired stays chosen.
        go(TaskView.results);
      } else {
        pickSection(null, next: TaskView.results);
      }
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => pairing = false);
    }
  }

  /// Goes to the boards of section [id] (null for all) the next round waits
  /// for, on Pairings.
  void showMissing(String? id) {
    void show() => resultsKeys[id ?? 'all']?.currentState?.showMissing();
    if (view == TaskView.results) return show();
    if (!go(TaskView.results)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => show());
  }

  /// Notes on the pairings just created, kept until the TD dismisses them.
  List<String> postNotes = const [];

  void sectionSettings() => dock.show(
    'settings-$sectionId',
    sectionSettingsPanel(c, sectionId!, dock.close),
  );

  /// Combine sections, with [ids] ticked.
  void combine(List<String> ids) => dock.show(
    'combine-${ids.join(' ')}',
    CombinePanel(
      key: ValueKey('combine-${ids.join(' ')}'),
      controller: c,
      sectionIds: ids,
      onClose: dock.close,
      // The players' new section is the one to look at next, unless every
      // section is on screen: its new pairings when Combine made some,
      // otherwise its roster.
      onCombined: (into) {
        dock.close();
        final latest = c.event!.sections
            .where((s) => s.id == into)
            .firstOrNull
            ?.rounds
            .lastOrNull;
        pickSection(
          sectionId == null ? null : into,
          next: latest != null && !latest.hasPlay ? TaskView.results : null,
        );
      },
    ),
  );

  /// Ctrl+L or the Players page: the Lookup panel, toggled.
  void lookup() => dock.id == 'lookup'
      ? dock.close()
      : dock.show(
          'lookup',
          LookupPanel(
            key: const ValueKey('lookup'),
            controller: c,
            onClose: dock.close,
          ),
        );

  void undo() => step(c.graph.back, c.undo);
  void redo() => step(c.graph.forward, c.redo);

  /// A routine step moves at once. One with consequences opens History on
  /// that step, where they are listed beside the button that commits it. What
  /// is typed in an open form is saved before History takes its place; that
  /// is then the last change, so nothing is undone until the next press.
  void step(int? node, void Function({bool acceptLosses}) move) {
    if (node == null) return;
    try {
      if (historyNeedsReview(c, node)) {
        final head = c.graph.head;
        if (!dock.canLeave() || c.graph.head != head) return;
        setState(() => historyReview = (node, ++_reviews));
        dock.claim('history');
        return;
      }
      move();
    } catch (e) {
      showFailure(context, e);
    }
  }

  void toggleHistory() {
    if (historyOpen) {
      dock.close();
    } else {
      historyAsked = true;
      dock.claim('history');
    }
  }

  void toggleEvent() {
    if (eventOpen) {
      dock.close();
    } else {
      dock.claim('event');
    }
  }

  void dockChanged() {
    _refused = false;
    historyOpen = dock.id == 'history';
    if (!historyOpen) {
      historyReview = null;
      historyAsked = false;
    }
    eventOpen = dock.id == 'event';
    c.workspaceState.write('historyPanel', historyOpen ? 'open' : 'closed');
    refresh();
    if (dock.id != null) {
      WidgetsBinding.instance.endOfFrame.then((_) {
        if (!mounted || dock.id == null) return;
        FocusManager.instance.applyFocusChangesIfNeeded();
        // Removing an editor can leave focus on the route outside our shortcuts.
        // Keep existing field focus; restore the workspace only when it lost it.
        if (!workspaceFocus.hasFocus) {
          workspaceFocus.requestFocus();
        }
      });
    } else {
      // A panel opened from a menu gives the focus back to that menu, long
      // closed: without this no shortcut works until the next click.
      WidgetsBinding.instance.endOfFrame.then((_) {
        FocusManager.instance.applyFocusChangesIfNeeded();
        final at = FocusManager.instance.primaryFocus?.context;
        if (mounted && at != null && !at.mounted) {
          workspaceFocus.requestFocus();
        }
      });
    }
  }

  void printCurrent() {
    final scope = printScope(c.event!, view, sectionId);
    if (view == TaskView.results) {
      // The page shown: the section's, or every section's once Undo has
      // removed the one chosen.
      resultsKeys[scope.sectionId ?? 'all']?.currentState?.printRound();
      return;
    }
    printSheets(
      context,
      c.event!,
      sectionId: scope.sectionId,
      kind: scope.kind,
      dock: dock,
      printing: widget.printing,
    );
  }

  /// Whether the last try to leave the event was refused.
  bool _refused = false;

  /// On the button that saves a copy, while the event's file is missing.
  final _saveCopy = FocusNode(debugLabel: 'save a copy');

  /// Asks what is open to save what is typed in it before the window closes
  /// or another event opens. False when it cannot: it stays open, showing
  /// why. False too while the event's file is missing, with the cursor on
  /// Save a copy, unless the way out is that copy ([toCopy]). The second try
  /// in a row is let go, so nobody is trapped; what was typed is kept as a
  /// draft in the event.
  bool canLeave({bool toCopy = false}) {
    c.checkFile();
    var saved = false;
    try {
      saved = dock.canLeave();
    } catch (error, stack) {
      Diagnostics.record(
        'save open form',
        'failed',
        error: error,
        stack: stack,
      );
      if (mounted) showFailure(context, error);
    }
    final gone = !toCopy && c.fileProblem != null;
    final leave = saved && !gone || _refused;
    _refused = !leave;
    if (!leave && gone) {
      // The warning may only be on its way to the screen.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) _saveCopy.requestFocus();
        })
        ..scheduleFrame();
    }
    return leave;
  }

  /// Close event, after the open panel has saved what it holds. With the
  /// event's file missing it waits once, as the window does.
  void closeEvent() {
    c.checkFile();
    if (c.fileProblem == null ? dock.close() : canLeave()) widget.onClose();
  }

  void keyboardHelp() => dock.id == 'keyboard-help'
      ? dock.close()
      : dock.show('keyboard-help', KeyboardHelpPanel(onClose: dock.close));

  /// The page shown: Players, Pairings or Export.
  Widget page(Section? section) => switch (view) {
    TaskView.players => PlayersView(
      key: ValueKey('players-${section?.id}'),
      controller: c,
      sectionId: section?.id,
      ratingRefresh: ratingRefresh,
      onRefreshRoster: refreshRoster,
      onRefreshRatings: startRatingRefresh,
      onSetUp: setUp,
      onNotes: registrationNotes,
      onSection: pickSection,
      newSectionRequested: newSectionRequested,
      onNewSectionShown: () => setState(() => newSectionRequested = false),
      onSectionsCreated: sectionsCreated,
    ),
    TaskView.results => ResultsView(
      key: resultsKeys.putIfAbsent(
        section?.id ?? 'all',
        () => GlobalKey<ResultsViewState>(),
      ),
      controller: c,
      sectionId: section?.id,
      onAddPlayers: () => go(TaskView.players),
      onNewSection: newSection,
      liveResults: liveResults,
      // The new pairings get the same review as freshly created ones.
      onRepaired: (id, round) => setState(
        () => postNotes = postReviewNotes(
          c.event!,
          PairingBatch(c.event!.revision, {id: round}, const {}),
        ),
      ),
    ),
    TaskView.reports => PlayerDetailsLayout(
      child: ReportsView(
        key: const ValueKey('reports'),
        controller: c,
        onResults: (id) => pickSection(id, next: TaskView.results),
        onPlayers: (id) => pickSection(id, next: TaskView.players),
        onBackups: showBackups,
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final e = c.event!;
    final section = e.sections.where((s) => s.id == sectionId).firstOrNull;
    // The pages read the controller freely, so they are built again for
    // whatever it announces, and left alone when only the workspace around
    // them changed.
    final content = keep('page', (
      view,
      section?.id,
      newSectionRequested,
      announced,
      minutes,
    ), () => page(section));
    // The rating report always covers every section.
    final showSections = view != TaskView.reports;
    if (showSections) followSectionViewport(context);
    SingleActivator command(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(
          key,
          control: !macShortcuts,
          meta: macShortcuts,
          shift: shift,
        );
    return Shortcuts(
      // Its focus node only routes keys; in the semantics tree it was a
      // window-sized control with no name.
      includeSemantics: false,
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.escape): _KeyIntent(
          dock.close,
        ),
        command(LogicalKeyboardKey.keyL): _KeyIntent(lookup),
        command(LogicalKeyboardKey.keyP): _KeyIntent(printCurrent),
        const SingleActivator(LogicalKeyboardKey.f1): _KeyIntent(help),
        const SingleActivator(LogicalKeyboardKey.f1, shift: true): _KeyIntent(
          keyboardHelp,
        ),
        // In a text field these keys belong to the field.
        command(LogicalKeyboardKey.keyZ): _KeyIntent(undo, inText: false),
        command(LogicalKeyboardKey.keyZ, shift: true): _KeyIntent(
          redo,
          inText: false,
        ),
        if (!macShortcuts)
          command(LogicalKeyboardKey.keyY): _KeyIntent(redo, inText: false),
        // By position in the strip: 1 is All sections, 2 the first section.
        for (final (i, key) in _digits.indexed) ...{
          command(key): _KeyIntent(() => pickNth(i)),
        },
        // ⌘H hides the app on a Mac; ⌘Y is History there, as in browsers.
        command(
          macShortcuts ? LogicalKeyboardKey.keyY : LogicalKeyboardKey.keyH,
        ): _KeyIntent(
          toggleHistory,
          inText: false,
        ),
      },
      child: Actions(
        actions: {_KeyIntent: _KeyAction(() => editingText)},
        child: Dock(
          controller: dock,
          child: Focus(
            focusNode: workspaceFocus,
            autofocus: true,
            child: Scaffold(
              // Names, IDs, scores and messages can be dragged over and copied.
              body: SelectionArea(
                contextMenuBuilder: SelectionMenu.build,
                child: TextFieldKeysInSelection(
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        keep(
                          'top bar',
                          (
                            e.name,
                            view,
                            eventOpen,
                            dock.id,
                            historyOpen,
                            macShortcuts,
                          ),
                          () => WorkspaceTopBar(
                            eventName: e.name,
                            eventOpen: eventOpen,
                            onToggleEvent: toggleEvent,
                            view: view,
                            onGo: go,
                            helpOpen: dock.id == 'help',
                            onHelp: help,
                            rulingsOpen: dock.id == 'rulings',
                            onRulings: rulings,
                            checkOpen: dock.id == 'check',
                            onCheck: checkEvent,
                            scoreboardOpen: dock.id == 'scoreboard',
                            onScoreboard: Scoreboard.supported
                                ? showScoreboard
                                : null,
                            keyboardHelpOpen: dock.id == 'keyboard-help',
                            onKeyboardHelp: keyboardHelp,
                            undoRedo: ListenableBuilder(
                              listenable: c,
                              builder: (context, _) => UndoRedoButtons(
                                undoLabel: c.undoLabel,
                                onUndo: c.canUndo ? undo : null,
                                redoLabel: c.redoLabel,
                                onRedo: c.canRedo ? redo : null,
                              ),
                            ),
                            historyOpen: historyOpen,
                            onToggleHistory: toggleHistory,
                            onTheme: widget.onTheme,
                            onClose: closeEvent,
                          ),
                        ),
                        if (e.practice) const PracticeBanner(),
                        if (showSections)
                          keep(
                            'tabs',
                            (view, e, c.pairingEvent, sectionId, pairing),
                            () => SectionTabs(
                              event: e,
                              sectionId: sectionId,
                              scroll: sectionScroll,
                              tabKey: (id) =>
                                  sectionKeys.putIfAbsent(id, GlobalKey.new),
                              onPick: pickSection,
                              onMenu: sectionMenu,
                              onNewSection: newSection,
                              onEditQuadPairings: editQuadPairings,
                              onSetUp: setUp,
                              onPairSideGame: pairSideGame,
                              tabsFirst: view == TaskView.players,
                              action:
                                  view == TaskView.players &&
                                      !firstRoundReady(
                                        e,
                                        c.pairingEvent,
                                        section,
                                      )
                                  ? null
                                  : PairingControl(
                                      event: e,
                                      pairingEvent: c.pairingEvent,
                                      section: section,
                                      pairing: pairing,
                                      onPair: pair,
                                      onPairSideGame: pairSideGame,
                                      onFinish: finish,
                                      onSetUp: setUp,
                                      onShowMissing: () =>
                                          showMissing(section?.id),
                                      onCombine: combine,
                                    ),
                            ),
                          ),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (c.openNotice case final notice?)
                                      MaterialBanner(
                                        key: const ValueKey('open-notice'),
                                        content: Text(notice),
                                        actions: [
                                          if (c.canReturnToLastSave)
                                            TextButton(
                                              onPressed: () {
                                                try {
                                                  c.returnToLastSave();
                                                } catch (e) {
                                                  showFailure(context, e);
                                                }
                                              },
                                              child: const Text(
                                                'Go back to the last save',
                                              ),
                                            ),
                                          TextButton(
                                            onPressed: c.dismissOpenNotice,
                                            child: const Text('Dismiss'),
                                          ),
                                        ],
                                      ),
                                    if (c.repository
                                        case final SqliteEventRepository file
                                        when !file.crashProtected)
                                      MaterialBanner(
                                        key: const ValueKey(
                                          'crash-unprotected',
                                        ),
                                        content: const Text(
                                          'This folder doesn’t let Meow-Chess protect the event file while it saves, so a crash or power cut could damage it. Keep backups on.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: showBackups,
                                            child: const Text('Backups…'),
                                          ),
                                        ],
                                      ),
                                    Expanded(
                                      child: LayoutBuilder(
                                        builder: (context, layout) {
                                          // Each tool docks in the same column
                                          // at the right, over the page.
                                          Widget docked(
                                            Widget panel,
                                          ) => Positioned(
                                            top: 0,
                                            bottom: 0,
                                            right: 0,
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                top: 16,
                                              ),
                                              child: ConstrainedBox(
                                                constraints: BoxConstraints(
                                                  maxWidth: detailsColumnWidth(
                                                    layout.maxWidth,
                                                  ),
                                                ),
                                                child: panel,
                                              ),
                                            ),
                                          );
                                          return Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              // Tab takes the page as one stop
                                              // between the section tabs and
                                              // the status bar. Sorted with
                                              // them, what it had scrolled
                                              // past the top came before the
                                              // toolbar, which Tab then never
                                              // reached.
                                              FocusTraversalGroup(
                                                child: content,
                                              ),
                                              // In the column kept free for
                                              // docked panels, so the notes
                                              // never push the page down,
                                              // nor pull it up when dismissed.
                                              // They wait while a panel is there,
                                              // the page's own card included.
                                              if (postNotes.isNotEmpty &&
                                                  dock.id == null)
                                                Positioned(
                                                  top: 16,
                                                  right: 0,
                                                  width: detailsColumnWidth(
                                                    layout.maxWidth,
                                                  ),
                                                  child: ConstrainedBox(
                                                    constraints: BoxConstraints(
                                                      maxHeight: math.max(
                                                        0,
                                                        layout.maxHeight - 32,
                                                      ),
                                                    ),
                                                    child: PostNotes(
                                                      notes: postNotes,
                                                      onDismiss: () => setState(
                                                        () => postNotes =
                                                            const [],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              if (dock.panel case final panel?)
                                                docked(panel),
                                              if (eventOpen)
                                                docked(
                                                  EventPanel(
                                                    key: eventPanel,
                                                    controller: c,
                                                    onClose: toggleEvent,
                                                    backLabel: dock.backLabel,
                                                  ),
                                                ),
                                              if (historyOpen)
                                                docked(
                                                  HistoryPanel(
                                                    controller: c,
                                                    review: historyReview,
                                                    takeFocus: historyAsked,
                                                    onClose: toggleHistory,
                                                  ),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        // It shows the time of the last save and backup.
                        keep('status bar', (
                          announced,
                          minutes,
                        ), () => statusBar(e)),
                      ],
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

  /// Keeps the chosen section tab in view when the window or text size
  /// changes.
  void followSectionViewport(BuildContext context) {
    final viewport = (
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context).scale(1),
    );
    if (sectionViewport != viewport) {
      sectionViewport = viewport;
      revealSection();
    }
  }

  /// A choice from a section tab's menu; [context] is the tab's.
  void sectionMenu(BuildContext context, SectionMenuAction action, String? id) {
    if (!mounted) return;
    final section = c.event!.sections.where((s) => s.id == id).firstOrNull;
    switch (action) {
      case SectionMenuAction.print:
        printSheets(
          context,
          c.event!,
          sectionId: id,
          kind: ReportKind.sections,
          dock: dock,
          printing: widget.printing,
        );
      case SectionMenuAction.preview:
        showPrint(
          context,
          c.event!,
          sectionId: id,
          kind: ReportKind.sections,
          dock: dock,
        );
      case SectionMenuAction.wallChart:
        printSheets(
          context,
          c.event!,
          sectionId: id,
          kind: ReportKind.wallChart,
          dock: dock,
          printing: widget.printing,
        );
      case SectionMenuAction.settings:
        if (pickSection(id)) sectionSettings();
      case SectionMenuAction.sideGame:
        if (pickSection(id)) pairSideGame(id);
      case SectionMenuAction.combine:
        if (pickSection(id)) combine([?id]);
      case SectionMenuAction.help:
        // The section may have gone while its menu was open.
        if (section == null) return;
        dock.show(
          'help',
          HelpPanel(
            controller: c,
            onClose: dock.close,
            articleId: switch (section.format) {
              Format.quad => 'quads',
              Format.swiss => 'swiss',
              _ => 'round-robin',
            },
          ),
        );
      case SectionMenuAction.delete:
        removeSection(id!);
    }
  }

  void help() => dock.id == 'help'
      ? dock.close()
      : dock.show('help', HelpPanel(controller: c, onClose: dock.close));

  void rulings() => dock.id == 'rulings'
      ? dock.close()
      : dock.show('rulings', RulingsPanel(controller: c, onClose: dock.close));

  /// The event checked for mistakes, starting with the section in view.
  void checkEvent() => dock.id == 'check'
      ? dock.close()
      : showCheck(view == TaskView.reports ? null : sectionId);

  void showCheck(String? scope) => dock.show(
    'check',
    CheckPanel(
      controller: c,
      sectionId: scope,
      // Changing section closes the panel; the check comes back beside
      // the section it pointed at.
      onOpen: (id, round, scope) {
        if (!pickSection(id, next: TaskView.results)) return;
        showCheck(scope);
        if (round == 0) return;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => resultsKeys[id]?.currentState?.showRound(round),
        );
      },
      onClose: dock.close,
    ),
  );

  /// The scoreboard's controls. What it shows is kept with the event.
  void showScoreboard() {
    if (dock.id == 'scoreboard') {
      dock.close();
      return;
    }
    final board = scoreboard ??= Scoreboard(
      source: c,
      // Quads show their schedule before its rounds are posted.
      event: () => c.event == null ? null : c.pairingEvent,
      settings: ScoreboardSettings.fromJson(
        c.workspaceState.readMap('scoreboard'),
      ),
    );
    dock.show(
      'scoreboard',
      ScoreboardPanel(
        scoreboard: board,
        event: () => c.event!,
        onSettings: () =>
            c.workspaceState.writeMap('scoreboard', board.settings.toJson()),
        onClose: dock.close,
      ),
    );
  }

  /// What is safe: when the file was last saved, when it was last backed
  /// up, and the revision. Backups open from here.
  // The status line's account of the last history move, worked out once
  // per move: summaries read saved states.
  // Compared by value: a record has no identity to rely on.
  Object? _movedFor;
  String? _moved;
  // Every save, history move included, advances the revision, so the
  // newest save time is read once per revision, not on every redraw.
  Object? _savedFor;
  String? _saved;
  // The last backup's time is read from the event file once after each
  // change the controller announces: an edit, a history move, or a backup
  // that ran or failed.
  bool _backupRead = false;
  String? _backedUp;

  Widget statusBar(Event e) {
    if (_savedFor != (c, e.revision)) {
      _savedFor = (c, e.revision);
      _saved = c.repository.lastSaved();
    }
    final saved = _saved;
    final move = c.lastMove;
    if (move != _movedFor) {
      _movedFor = move;
      _moved = move == null
          ? null
          : switch (move.verb) {
              'Undid' => 'Undid: ${historyStep(c, move.from).title}',
              'Redid' => 'Redid: ${historyStep(c, move.to).title}',
              _ =>
                'Went to the version from ${historyTime(c.graph.nodes[move.to]!.timestamp)}',
            };
    }
    if (!_backupRead) {
      _backupRead = true;
      final backup = c.repository.readPreference('lastBackup')?.split('|');
      _backedUp = backup != null && backup.length > 2 ? backup[2] : null;
    }
    final backedUp = _backedUp == null ? null : historyTime(_backedUp!);
    // Opened again on the version gone back to, which looks like the newest.
    final latest = c.latestNode;
    final earlier = move == null && latest != null && latest != c.graph.head;
    // Rebuilt by itself for a print's progress or a failed draft write.
    return ListenableBuilder(
      listenable: Listenable.merge([
        dock.printStatus,
        stateFailed,
        ?widget.storage,
      ]),
      builder: (context, _) => statusLine(
        e,
        saved,
        move,
        backedUp,
        returnTo: earlier ? latest : null,
      ),
    );
  }

  Widget statusLine(
    Event e,
    String? saved,
    ({String verb, int from, int to})? move,
    String? backedUp, {
    int? returnTo,
  }) {
    final printing = dock.printStatus.value;
    return WorkspaceStatusBar(
      printing: printing?.message,
      printingNow: printing?.sending ?? false,
      // A history move saves too, so this is the newest audit, not the
      // time of the version the event is on.
      savedAt: saved == null ? null : historyTime(saved),
      saving: !c.repository.stored,
      saved: c.fileProblem == null,
      warning: warning,
      warningFocus: _saveCopy,
      moved: returnTo == null ? _moved : 'The event is on an earlier version',
      moveBack: switch (move?.verb) {
        'Undid' => 'Redo',
        'Redid' => 'Undo',
        null => returnTo == null ? null : 'Return to latest',
        _ => 'Go back',
      },
      onMoveBack: move == null
          ? returnTo == null
                ? null
                : () => step(
                    returnTo,
                    ({bool acceptLosses = false}) =>
                        c.restore(returnTo, acceptLosses: acceptLosses),
                  )
          : switch (move.verb) {
              'Undid' => redo,
              'Redid' => undo,
              _ => () => step(
                move.from,
                ({bool acceptLosses = false}) =>
                    c.restore(move.from, acceptLosses: acceptLosses),
              ),
            },
      // The browser version has no folders; copies are downloads.
      backup: kIsWeb
          ? 'Download a copy'
          : e.backupFolder.isEmpty
          ? 'No backup folder'
          // Said by the warning, unless that is about something worse.
          : c.backupWarning != null && c.fileWarning != null
          ? 'Backup failed'
          : backedUp == null
          ? 'Backups on'
          : 'Backup $backedUp',
      notice: NoticeSlot(controller: c, onUndo: undo),
      path: widget.path,
      onBackups: showBackups,
      workspaceStateFailed: stateFailed.value,
      onRetryWorkspaceState: c.workspaceState.retry,
    );
  }

  /// What has gone wrong with the file or its backup, with what to do about
  /// it. A file that is not saved comes before a backup that failed.
  StatusWarning? get warning {
    if (c.fileWarning case final text?) {
      return (
        text: text,
        actions: [
          if (c.repository.keptCopy case final kept?)
            (
              label: 'Open that copy',
              run: () {
                if (canLeave(toCopy: true)) widget.onOpenCopy?.call(kept);
              },
            ),
          (
            label: kIsWeb ? 'Download a copy' : 'Save a copy…',
            // What is typed goes into the copy.
            run: () async {
              if (!canLeave(toCopy: true)) return;
              final copy = await WorkspaceActions(context, c).saveCopy();
              if (copy != null) widget.onOpenCopy?.call(copy);
            },
          ),
        ],
      );
    }
    if (c.backupWarning case final text?) {
      return (text: text, actions: [(label: 'Retry', run: c.secondaryBackup)]);
    }
    return null;
  }

  void showBackups() => dock.id == 'backups'
      ? dock.close()
      : dock.show(
          'backups',
          BackupsPanel(
            key: const ValueKey('backups'),
            controller: c,
            onClose: dock.close,
          ),
        );

  /// Ctrl+Z inside a text field belongs to the field, not event history. In
  /// Search after a result, with nothing typed since, it is for the result.
  bool get editingText =>
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null &&
      !resultsKeys.values.any((k) => k.currentState?.searchRests ?? false);
}

/// What Ctrl+P prints on [view]: the section shown, if it still exists,
/// on Players and Pairings; the whole packet for every section on Export.
({ReportKind kind, String? sectionId}) printScope(
  Event e,
  TaskView view,
  String? sectionId,
) {
  final shown = e.sections.where((s) => s.id == sectionId).firstOrNull?.id;
  return switch (view) {
    TaskView.players => (kind: ReportKind.sections, sectionId: shown),
    TaskView.results => (kind: ReportKind.packet, sectionId: shown),
    TaskView.reports => (kind: ReportKind.packet, sectionId: null),
  };
}

/// A workspace shortcut. One that is not [inText] leaves the key to a
/// focused text field, so the field's own undo and editing keys work.
class _KeyIntent extends Intent {
  const _KeyIntent(this.run, {this.inText = true});
  final VoidCallback run;
  final bool inText;
}

class _KeyAction extends Action<_KeyIntent> {
  _KeyAction(this.editingText);
  final bool Function() editingText;

  @override
  bool isEnabled(_KeyIntent intent) => intent.inText || !editingText();

  @override
  Object? invoke(_KeyIntent intent) {
    intent.run();
    return null;
  }
}
