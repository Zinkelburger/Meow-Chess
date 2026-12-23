import 'result_format.dart';
import 'result_keys.dart';
import 'player_actions.dart';
import 'quad_pairings_panel.dart';
import 'formats/bughouse_panel.dart' show showBughousePartners;
import 'formats/holland_panel.dart';
import '../domain/holland.dart' show isHollandPrelim;
import 'formats/ladder_view.dart';
import '../infrastructure/reports.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';

import '../application/diagnostics.dart';
import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/event_check.dart' show CheckFinding, pairingConcerns;
import '../domain/model.dart';
import '../domain/pairing.dart';
import 'dialogs.dart';
import 'focus_pool.dart';
import 'membership_style.dart' show attentionColor;
import 'kept_rows.dart';
import 'live_results.dart';
import 'result_correction_panel.dart';
import 'player_panel.dart';
import 'player_format.dart';
import 'score_box_look.dart';
import 'side_panel.dart';
import 'sticky_table.dart';
import 'players_view.dart';
import 'pairing_review.dart';
import 'pane_controls.dart';
import 'panels.dart';
import 'results_view_model.dart';
import 'theme.dart';
import 'workspace_status.dart';

export 'results_view_model.dart' show BoardRow;

part 'results_view_widgets.dart';

/// Pairings and results, laid out like the wall sheet: round and result count,
/// then one row per board with a score box either side. Typing 1/W, 0/L or D in
/// one player's box fills in the other. Earlier rounds open read-only.
class ResultsView extends StatefulWidget {
  const ResultsView({
    required this.controller,
    this.sectionId,
    this.onAddPlayers,
    this.onNewSection,
    this.liveResults,
    this.onRepaired,
    super.key,
  });
  final TournamentController controller;
  final String? sectionId;

  /// Told the section and its new round once Re-pair round has replaced
  /// the pairings, so the page's owner can show what is worth checking.
  final void Function(String sectionId, Round round)? onRepaired;

  /// Results from the club website; without it the page offers none.
  final LiveResults? liveResults;

  /// Where the empty page sends the director next: the Players page while
  /// the event has no players, and creating a section once it has. Each
  /// button is shown only when its callback is given.
  final VoidCallback? onAddPlayers, onNewSection;
  @override
  State<ResultsView> createState() => ResultsViewState();
}

class ResultsViewState extends State<ResultsView> {
  final panel = GlobalKey<PlayerPanelState>();
  String? openPlayerId;

  /// Where the open player panel should start, such as `byes`.
  String? openFocus;
  TournamentController get c => widget.controller;

  /// Edits pending in the open player card are applied before the card is
  /// closed or replaced. False when they cannot be saved: the card then
  /// stays open on its error and nothing else happens.
  bool applyCardEdits() => panel.currentState?.applyEdits() ?? true;

  void showPlayer(String? id, {String? focus}) {
    if (!applyCardEdits()) return;
    if (id != null) {
      Dock.maybeOf(context)?.claim(panelOwner);
    } else if (Dock.maybeOf(context)?.id == panelOwner) {
      Dock.maybeOf(context)?.close();
    }
    setState(() {
      openPlayerId = id;
      openFocus = focus;
      assumeFor = null;
      repairing = false;
    });
    if (id == null) return settle();
    // Result shortcuts should not fire while inspecting a player.
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// The menu of the player [id], at [position]. Closed without opening
  /// anything, it gives the cursor back.
  Future<void> showMenuOf(String id, Offset position) async {
    final dock = Dock.maybeOf(context), was = (dock?.id, openPlayerId);
    await showPlayerMenu(
      context,
      c,
      id,
      position,
      onByes: (id) => showPlayer(id, focus: 'byes'),
    );
    if (mounted && (dock?.id, openPlayerId) == was) settle();
  }

  /// Starts where the boards were left, so coming back shows no other place
  /// first.
  late final scroll = ScrollController(initialScrollOffset: scrollOffset);
  final jump = TextEditingController();
  final searchNode = FocusNode(debugLabel: 'board search');

  /// The search whose last board has just got its result; null once anything
  /// is typed in Search.
  String? searched;

  /// The cursor waits in Search for the next slip's number.
  bool get searchRests =>
      searchNode.hasPrimaryFocus &&
      jump.text.isNotEmpty &&
      jump.text == searched;

  /// Why the boards not started are being paired again, the boards the
  /// director says have started, and the late entries ticked or unticked by
  /// hand; all outlive closing the panel.
  final repairReason = TextEditingController();
  final repairKept = <int>{};
  final repairLate = <String, bool>{};

  /// Score boxes by '$gameId-w' / '$gameId-b'; each build frees the boxes
  /// of games it no longer shows.
  late final boxes = FocusNodePool((key) {
    final white = key.endsWith('-w');
    final node = FocusNode(
      debugLabel:
          'score ${key.substring(0, key.length - 2)} ${white ? 'white' : 'black'}',
    );
    node.addListener(() {
      if (node.hasFocus) {
        activeBox = key;
        invalidKey = false;
        // Back on a board: the status line names it again.
        allEntered = false;
        // When this box goes, the cursor goes where [settle] says.
        focusAlone(node);
        remember();
      } else if (!white && activeBox == key) {
        // Black's column is for the one entry it was chosen for. Slips are
        // read White first, so coming back from anywhere is to White's box.
        activeBox = boxKey(gameOfBox(key), true);
      }
    });
    return node;
  });
  bool busy = false;
  bool get missingOnly =>
      c.workspaceState.read('pairings-missing-only') == 'true';
  final crosstableHeading = GlobalKey();
  final stackedScroll = ScrollController();

  /// Which rounds are on screen, and whether an earlier one is being
  /// corrected.
  final selection = RoundSelection();

  /// Every board was entered; focus rests on the completion status.
  bool allEntered = false;
  late final doneNode = FocusNode(
    debugLabel: 'all results entered',
    // Nothing to press there, so Tab goes past it.
    skipTraversal: true,
    onKeyEvent: (_, event) =>
        escapesSearch(event) ? KeyEventResult.handled : KeyEventResult.ignored,
  );

  /// Ends a search of the boards when [event] is Esc, wherever the cursor is
  /// among them.
  bool escapesSearch(KeyEvent event) {
    if (jump.text.isEmpty || commandKey(event) != LogicalKeyboardKey.escape) {
      return false;
    }
    if (event is KeyDownEvent) endSearch();
    return true;
  }

  /// Esc after looking a board up: every board again, and the cursor on the
  /// first still to enter.
  void endSearch() {
    setState(jump.clear);
    WidgetsBinding.instance.addPostFrameCallback((_) => focusFirst());
  }

  /// A printable key that is not a result was typed; the legend says which
  /// keys are.
  bool invalidKey = false;

  /// The last key was 5, = or a decimal point: the legend leads with the
  /// draw key.
  bool drawHint = false;

  /// The one score box Tab enters the grid at.
  String? entryBox;
  void showCrosstable() {
    final target = crosstableHeading.currentContext;
    if (target != null) Scrollable.ensureVisible(target);
  }

  /// Editing pairings: two clicked players swap places.
  bool swapping = false;

  String? swapPick;

  /// Why the last swap was refused, until the next click.
  String? swapProblem;

  /// The round being edited, and its score groups as they were when editing
  /// began.
  int? swapRound;
  Map<int, int>? swapGroups;

  void startSwapping(Section section, Round round) => setState(() {
    swapRound = round.number;
    swapGroups = boardGroups(c.event!, section, round);
    swapping = true;
    swapPick = swapProblem = null;
  });

  void stopSwapping() {
    swapping = false;
    swapRound = null;
    swapGroups = null;
    swapPick = swapProblem = null;
  }

  /// The game whose pairing-only assumption is open in the side panel.
  String? assumeFor;

  /// Re-pairing the boards not started is open in the side panel.
  bool repairing = false;
  String roundSignature = '';

  String get preference => 'results-${widget.sectionId ?? 'all'}';
  String get panelOwner => 'results-panel-${widget.sectionId ?? 'all'}';
  String? activeBox;

  /// The board the cursor was on when its result came from elsewhere, as from
  /// the website.
  String? answered;
  bool ready = false;

  /// Whose box each result was typed in here (true for White's), so undoing
  /// one puts the cursor back where its key was pressed.
  final typedIn = <String, bool>{};

  /// The boards as last drawn, and the last Undo or Redo already followed.
  late Event seen;
  ({String verb, int from, int to})? seenMove;

  bool dockOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final open = Dock.maybeOf(context)?.id != null;
    if (dockOpen && !open) settle();
    dockOpen = open;
  }

  @override
  void initState() {
    super.initState();
    seen = c.pairingEvent;
    seenMove = c.lastMove;
    widget.liveResults?.addListener(liveChanged);
    liveShown = widget.liveResults?.shown ?? false;
    selection.showAllRounds = allQuads;
    roundSignature = signature();
    final saved = c.workspaceState.readMap(preference);
    if (c.workspaceState.read('pairings-missing-only') == null) {
      c.workspaceState.write(
        'pairings-missing-only',
        '${saved['missingOnly'] == true}',
      );
    }
    final restored = SavedResultsView.restore(saved, roundSignature);
    if (restored != null) {
      selection
        ..selectedRound = restored.round
        ..showAllRounds = restored.allRounds
        ..scheduleRounds = restored.scheduleRounds;
      jump.text = restored.search;
      activeBox = restored.box;
      scrollOffset = restored.scroll;
    }
    ready = true;
    jump.addListener(remember);
    scroll.addListener(scrolled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final at = activeBox == null ? null : gameOfBox(activeBox!);
      visibleRows().any((r) => r.game.id == at) ? resume(at!) : focusFirst();
    });
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    remember();
  }

  void printRound() => showPrint(
    context,
    c.event!,
    sectionId: widget.sectionId,
    roundNumber: sections.every(hasFixedQuadSchedule)
        ? null
        : selection.selectedRound,
    kind: ReportKind.packet,
  );

  Iterable<Section> get sections => c.pairingEvent.sections.where(
    (s) => widget.sectionId == null || s.id == widget.sectionId,
  );

  bool get allQuads =>
      sections.isNotEmpty && sections.every(hasFixedQuadSchedule);

  String signature() => roundCountSignature(sections);

  @override
  void didUpdateWidget(covariant ResultsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveResults != widget.liveResults) {
      oldWidget.liveResults?.removeListener(liveChanged);
      widget.liveResults?.addListener(liveChanged);
      liveShown = widget.liveResults?.shown ?? false;
    }
    final next = signature();
    // A round was posted or undone: go back to the current round.
    if (roundSignature.isNotEmpty && next != roundSignature) {
      selection.reset(allQuads: allQuads);
      allEntered = invalidKey = false;
      activeBox = _aim = null;
      jump.clear();
      // Missing only was for the round just finished: in the new one each
      // board would vanish as it is typed.
      int paired(Event e) => e.sections.fold(0, (n, s) => n + s.rounds.length);
      if (paired(c.pairingEvent) > paired(seen)) {
        c.workspaceState.write('pairings-missing-only', 'false');
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (scroll.hasClients) scroll.jumpTo(0);
        focusFirst();
      });
    } else {
      if (activeBox case final was?) {
        final now = sameBoard(seen, c.pairingEvent, gameOfBox(was));
        if (now != gameOfBox(was)) {
          activeBox = now == null ? null : boxKey(now, true);
          _aim = null;
          settle();
        }
      }
      final at = boxes.focusedKey;
      if (at != null && _aim == null && !_resting && c.lastMove == seenMove) {
        // A swap or a re-pairing replaces the board instead: that is no
        // answer, and the cursor goes to the new one.
        bool? done(Event e) => e.games
            .where((g) => g.id == gameOfBox(at))
            .firstOrNull
            ?.outcome
            .resolved;
        if (done(seen) == false && done(c.pairingEvent) == true) {
          answered = gameOfBox(at);
        }
      }
      followMove();
    }
    seen = c.pairingEvent;
    seenMove = c.lastMove;
    roundSignature = next;
    remember();
  }

  @override
  void dispose() {
    widget.liveResults?.removeListener(liveChanged);
    remember();
    scrollSave?.cancel();
    ready = false;
    boxes.dispose();
    doneNode.dispose();
    scroll.dispose();
    stackedScroll.dispose();
    jump.dispose();
    searchNode.dispose();
    repairReason.dispose();
    super.dispose();
  }

  /// Whether the website-results strip is above the boards. The strip
  /// redraws itself as readings come in; the page only when it comes or
  /// goes.
  bool liveShown = false;
  void liveChanged() {
    final shown = widget.liveResults?.shown ?? false;
    if (shown != liveShown && mounted) setState(() => liveShown = shown);
  }

  /// The board rows as last built.
  final _kept = KeptRows();

  @override
  void reassemble() {
    super.reassemble();
    _kept.clear();
  }

  /// Everything a board's row shows.
  List<Object?> _rowFacts(
    Event e,
    BoardRow row,
    Map<String, int>? before,
    Set<String> swappable,
    Set<String> concerns,
    String? entryBox,
  ) {
    final g = row.game, s = row.section;
    return [
      g,
      s.id,
      s.format,
      s.doubleGames,
      s.rounds.length,
      s.plannedRounds,
      row.round.number,
      selection.locked(row),
      isEarlierRound(s, row.round),
      before == null,
      for (final white in [true, false]) ...[
        e.player(white ? g.white : g.black),
        switch (white ? g.whitePartner : g.blackPartner) {
          '' => null,
          final id => e.player(id),
        },
        before?[white ? g.white : g.black],
        swappable.contains(white ? g.white : g.black),
        swapPick == (white ? g.white : g.black),
        concerns.contains(white ? g.white : g.black),
        chartRating(e, s, e.player(white ? g.white : g.black)),
        box(g.id, white),
        box(g.id, white).hasFocus,
        boxKey(g.id, white) == entryBox,
        if (!g.outcome.played)
          statusLabel(e, StatusAction.withdraw, [white ? g.white : g.black]),
      ],
    ];
  }

  FocusNode box(String gameId, bool white) => boxes.node(boxKey(gameId, white));

  List<BoardRow> rows() => boardRows(sections, selection);

  List<BoardRow> visibleRows() => filterBoardRows(
    rows(),
    c.event!,
    query: jump.text,
    missingOnly: missingOnly,
  );

  /// The last scroll offset, kept after the list detaches on dispose.
  double scrollOffset = 0;
  Timer? scrollSave;

  /// Scrolling only notes the offset; it is saved once scrolling settles,
  /// not written and broadcast on every frame.
  void scrolled() {
    if (scroll.hasClients) scrollOffset = scroll.offset;
    scrollSave?.cancel();
    scrollSave = Timer(const Duration(milliseconds: 400), remember);
  }

  /// What was last saved, so a focus change or rebuild that alters nothing
  /// costs no write.
  String? remembered;

  void remember() {
    if (!ready) return;
    scrollSave?.cancel();
    scrollSave = null;
    final state = SavedResultsView(
      signature: roundSignature,
      round: selection.selectedRound,
      allRounds: selection.showAllRounds,
      scheduleRounds: selection.scheduleRounds,
      search: jump.text,
      box: activeBox,
      scroll: scroll.hasClients ? scroll.offset : scrollOffset,
    ).toMap();
    final next = '$state';
    if (next == remembered) return;
    if (c.workspaceState.writeMap(preference, state)) remembered = next;
  }

  /// The rows last drawn (section headings, score groups and byes
  /// included) and where each board sits among them. Empty whenever no
  /// boards are drawn, so a jump never uses positions from an older sheet.
  SheetLayout _sheet = SheetLayout.empty;

  /// Whether [node]'s box is on screen now. The boards are a lazy list, and
  /// a node keeps the context of a row the list has since dropped, so only
  /// a mounted context counts.
  static bool _built(FocusNode node) => node.context?.mounted ?? false;

  /// A click on a board's row. A name waits to see whether a click is the
  /// first of two; when its row is taken down meanwhile, the click arrives
  /// while the page is being drawn, for a board no longer there.
  void clickBoard(String gameId) {
    if (WidgetsBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      focusBox(gameId, true);
    }
  }

  /// The box the cursor is on its way to, until that box has been drawn and
  /// brought into view. Only the last one asked for counts, and the page
  /// scrolls for it once a frame, however fast keys come.
  ({String game, bool white, bool typing, bool asked})? _aim;
  bool _aiming = false;
  int _tries = 0;

  /// The last result is in and the cursor is on its way to the completion
  /// status; see [rest].
  bool _resting = false;

  /// Puts the cursor in a box. The page scrolls only when the box is cut off,
  /// and then no further than it takes, except that [typing] a result brings
  /// the next boards into sight too.
  void focusBox(String gameId, bool white, {bool typing = false}) {
    _resting = false;
    _tries = 8;
    final node = box(gameId, white), there = _built(node);
    _aim = (game: gameId, white: white, typing: typing, asked: there);
    if (there) {
      node.requestFocus();
    } else if (!_aiming) {
      _jumpNear(gameId);
    }
    _arriveNextFrame();
  }

  void _arriveNextFrame() {
    if (_aiming) return;
    _aiming = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _arrive())
      ..ensureVisualUpdate();
  }

  /// Brings a board that has scrolled away, or was never reached, within
  /// reach, so its box is drawn.
  void _jumpNear(String gameId) {
    if (!scroll.hasClients) return;
    if (_sheet.itemOf[gameId] case final index?) {
      scroll.position.jumpTo(_offsetNear(index));
    }
  }

  void _arrive() {
    _aiming = false;
    final to = _aim;
    if (!mounted || to == null) return;
    final node = box(to.game, to.white), target = node.context;
    if (target != null && target.mounted) {
      _aim = null;
      // Asked only once: what has been clicked since keeps the cursor.
      if (!to.asked) node.requestFocus();
      to.typing ? _keepInView(to.game, target) : revealFully(target);
      return;
    }
    if (_tries-- > 0) {
      _aim = (game: to.game, white: to.white, typing: to.typing, asked: false);
      _jumpNear(to.game);
      return _arriveNextFrame();
    }
    // Out of reach: never leave the cursor on the board just entered, where
    // the next key would change its result, and never ask a dropped box for
    // focus, which it would take later at random.
    _aim = null;
    if (boxes.hasPrimaryFocus) dropFocus(context);
  }

  /// Scrolls only when [target]'s row is near an edge, and then far enough
  /// to stand three boards from the top: one jump now and then, with the next
  /// boards in sight, not a nudge at every key.
  void _keepInView(String gameId, BuildContext target) {
    // The boards' own list, or the whole page where that is what scrolls.
    final scroller = Scrollable.maybeOf(target, axis: Axis.vertical);
    final row = target.findRenderObject();
    final pane = scroller?.context.findRenderObject();
    if (scroller == null || row is! RenderBox || pane is! RenderBox) return;
    final position = scroller.position;
    final top =
        position.pixels + row.localToGlobal(Offset.zero, ancestor: pane).dy;
    final height = row.size.height;
    // Three boards ahead and two behind where there are that many, less where
    // the pane is small. Rows are a little taller than their boxes.
    final index = _sheet.itemOf[gameId] ?? 0;
    final boards = _sheet.itemOf.values;
    final after = math.min(3, boards.where((i) => i > index).length);
    final before = math.min(2, boards.where((i) => i < index).length);
    final ahead = math.min(
      height * 1.4 * after,
      position.viewportDimension / 3,
    );
    final behind = math.min(
      height * 1.4 * before,
      position.viewportDimension / 4,
    );
    // Column heads and keys that stay as the page scrolls lie over its ends.
    final heads = StickyTable.headOver(target);
    final foot = StickyTable.footOver(target);
    if (top - behind - heads >= position.pixels &&
        top + height + ahead + foot <=
            position.pixels + position.viewportDimension) {
      return;
    }
    final lead = math.min(
      heads + height * 1.4 * 3,
      position.viewportDimension / 3,
    );
    position.jumpTo(
      (top - lead).clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  /// The scroll offset that brings row [target] into view, a third of the
  /// way down. Worked out from the boards on screen now, whose positions
  /// and spacing are measured, so a long round with headings, score groups
  /// and byes between the boards is reached in a jump or two.
  double _offsetNear(int target) {
    final position = scroll.position;
    final anchors = <(int, double)>[];
    for (final MapEntry(key: id, value: index) in _sheet.itemOf.entries) {
      // Only rows still on the list: a dropped row's context is defunct.
      final row = boxes['$id-w']?.context;
      if (row == null || !row.mounted) continue;
      final object = row.findRenderObject();
      if (object == null || !object.attached) continue;
      final viewport = RenderAbstractViewport.maybeOf(object);
      if (viewport == null) continue;
      anchors.add((index, viewport.getOffsetToReveal(object, 0).offset));
    }
    final lead = position.viewportDimension / 3;
    double offset;
    if (anchors.length >= 2) {
      anchors.sort((a, b) => a.$1.compareTo(b.$1));
      final (first, firstAt) = anchors.first;
      final (last, lastAt) = anchors.last;
      final perRow = (lastAt - firstAt) / math.max(1, last - first);
      final (from, fromAt) = target < first ? anchors.first : anchors.last;
      offset = fromAt + (target - from) * perRow - lead;
    } else {
      final total = position.maxScrollExtent + position.viewportDimension;
      offset = total * target / math.max(1, _sheet.items.length) - lead;
    }
    return offset.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  /// Puts the cursor in White's box on the first board without a result.
  /// With every result in, it rests where the next key replaces none.
  void focusFirst() {
    if (!mounted) return;
    final row = firstOpenRow(visibleRows());
    if (row != null) resume(row.game.id);
  }

  /// Shows the boards still without a result and puts the cursor on the
  /// first: the current round with Missing only on, or, when only an earlier
  /// round is short of results, that round.
  void showMissing() {
    if (!applyCardEdits()) return;
    bool short(Round r) => r.games.any((g) => !g.outcome.resolved);
    final latest = sections.any(
      (s) => s.rounds.isNotEmpty && short(s.rounds.last),
    );
    final earlier = [
      for (final s in sections)
        for (final r in s.rounds)
          if (short(r)) r.number,
    ];
    setState(() {
      stopSwapping();
      jump.clear();
      selection.reset(allQuads: allQuads);
      if (!latest && !allQuads && earlier.isNotEmpty) {
        selection.selectedRound = earlier.reduce(math.min);
      }
      c.workspaceState.write('pairings-missing-only', 'true');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => focusFirst());
  }

  /// Puts the cursor back on the boards at [gameId], or where it belongs
  /// instead (see [restingGame]), always in White's column.
  void resume(String gameId) {
    final to = restingGame(visibleRows(), gameId);
    to == null ? rest() : focusBox(to, true);
  }

  /// Nothing is left to enter: the cursor moves to the completion status,
  /// so the next key changes nothing. After a search it moves to Search,
  /// where the next slip's number replaces this one.
  void rest() {
    _aim = null;
    setState(() => allEntered = true);
    if (jump.text.trim().isNotEmpty) {
      searched = jump.text;
      jump.selection = TextSelection(
        baseOffset: 0,
        extentOffset: jump.text.length,
      );
      return searchNode.requestFocus();
    }
    _resting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_resting) return;
      _resting = false;
      _built(doneNode) ? focusAlone(doneNode) : dropFocus(context);
    });
  }

  /// Whether the cursor may be moved without taking focus from a field, a
  /// button, a panel or the crosstable.
  bool get cursorFree {
    FocusManager.instance.applyFocusChangesIfNeeded();
    return boxes.hasPrimaryFocus ||
        doneNode.hasPrimaryFocus ||
        searchRests ||
        focusIsIdle(context);
  }

  /// The one rule for where the cursor goes when the director has not put it
  /// anywhere: the box it was in is gone (a swap, a re-pairing, a filter, a
  /// result from elsewhere), or a panel, card or menu closes. In a box still
  /// listed it stays, as it does in a field, on a button or in the
  /// crosstable. Otherwise it goes to the board it was last on while that has
  /// no result, or to the first without one (see [restingGame]): the next
  /// slip never replaces a result.
  void settle() {
    // Noted now: a closing panel gives the focus to where it was opened from,
    // which may be a board left long ago.
    final at = boxes.focusedKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Already on its way, as after a result.
      if (!mounted || _aim != null || _resting) return;
      final last = activeBox;
      if (at != null && visibleRows().any((r) => r.game.id == gameOfBox(at))) {
        return focusBox(gameOfBox(at), at.endsWith('-w'));
      }
      if (!cursorFree) return;
      last == null ? focusFirst() : resume(gameOfBox(last));
    });
  }

  /// After Undo, Redo or a move in History, the cursor follows the result:
  /// to the box an undone key was typed in, so the right key lands there,
  /// and past a result that is back.
  void followMove() {
    final move = c.lastMove;
    if (move == null || move == seenMove) return;
    final id = oneResultChanged(seen, c.pairingEvent);
    final undone = move.verb == 'Undid';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final free = cursorFree;
      final listed = visibleRows().any((r) => r.game.id == id);
      if (undone && listed) {
        final white = typedIn[id] ?? true;
        if (free) {
          focusBox(id!, white);
        } else {
          activeBox = boxKey(id!, true);
          setState(() {});
        }
      } else if (boxes.hasPrimaryFocus) {
        // The undone board is not on screen, so a key meant for it must not
        // land on the board that is.
        if (undone && id != null) return dropFocus(context);
        resume(listed ? id! : gameOfBox(activeBox!));
      }
    });
  }

  /// Moves [by] boards up or down, keeping the same side.
  void step(String gameId, bool white, int by) {
    final next = stepFrom(visibleRows(), gameId, by);
    if (next != null) focusBox(next, white);
  }

  /// Enter: on to the next board missing a result, or with [by] -1 back to
  /// the one before, never onto one a key would replace. In an earlier
  /// round, where every key is refused or reviewed, simply the next board.
  void skip(BoardRow row, int by) {
    final id = row.game.id;
    if (isEarlierRound(row.section, row.round)) return step(id, true, by);
    final ids = [for (final r in visibleRows()) r.game.id];
    final next = nextOpenGame(
      by < 0 ? ids.reversed.toList() : ids,
      visibleRows(),
      id,
    );
    if (next != null) return focusBox(next, true, typing: true);
    row.game.outcome.resolved ? rest() : focusBox(id, true);
  }

  /// After a result: White's box on the next board still missing one, in the
  /// [order] the boards had before the save (Missing only hides the board
  /// just entered), wrapping to an earlier skipped board. A result typed in
  /// Black's box, such as an absent Black's F, is one entry: the slips
  /// after it are read White first again. With none left, focus moves to the
  /// completion status so the next key changes nothing. Clearing a result
  /// keeps the cursor where it is, on the [white] or Black side.
  void advance(
    String gameId,
    bool white,
    Outcome outcome, {
    List<String>? order,
  }) {
    if (outcome == Outcome.unreported) {
      focusBox(gameId, white);
      return;
    }
    final ids = order ?? [for (final r in visibleRows()) r.game.id];
    final open = rows();
    final next = nextOpenGame(ids, open, gameId);
    if (next == null) return rest();
    // An absent player is absent from the second game of the match too, where
    // they have the other color: the cursor goes to them, not to White.
    Game game(String id) => open.firstWhere((r) => r.game.id == id).game;
    final to = game(next), from = game(gameId);
    final absent = white ? from.white : from.black;
    final same =
        isForfeit(outcome) &&
        {to.white, to.black}.containsAll([from.white, from.black]);
    focusBox(next, !same || to.white == absent, typing: true);
  }

  /// A key on a score box applies at once. Replacing or clearing a result
  /// already recorded says so in a notice with Undo (see [save]); where
  /// later rounds depend on the result, the review opens beside the table
  /// before anything is committed.
  void enter(BoardRow row, Outcome outcome, {required bool white}) {
    if (busy) return;
    if (selection.locked(row)) {
      setState(() => selection.nudged = true);
      return;
    }
    if (row.game.outcome == outcome) {
      advance(row.game.id, white, outcome);
      return;
    }
    if (c.correctionHasDependencies(row.game.id)) {
      // Later rounds depend on this result, so it opens beside the table.
      openResultCorrection(
        context,
        c,
        row.game.id,
        outcome: outcome,
        white: white,
      );
      return;
    }
    save(row, outcome, white: white);
  }

  /// Several sections are on screen. The only section is the one on screen,
  /// whichever tab is chosen.
  bool get everySection =>
      widget.sectionId == null && c.event!.sections.length != 1;

  /// What replacing the result of [row] did, for the notice with Undo.
  String overwriteNotice(BoardRow row, Outcome before, Outcome now) =>
      overwriteNoticeText(
        row,
        before,
        now,
        everySection: everySection,
        allRounds: selection.allRoundsOf(row.section),
      );

  void save(
    BoardRow row,
    Outcome outcome, {
    required bool white,
    String why = '',
  }) {
    busy = true;
    final order = [for (final r in visibleRows()) r.game.id];
    final before = row.game.outcome;
    try {
      c.recordResult(row.game.id, outcome, reason: why);
    } catch (e) {
      if (mounted) showFailure(context, e);
      return;
    } finally {
      busy = false;
    }
    typedIn[row.game.id] = white;
    // A recorded result was replaced or cleared by one key: never silently.
    if (mounted && before != Outcome.unreported && before != outcome) {
      showUndoNotice(context, c, overwriteNotice(row, before, outcome));
    }
    // Saved. Moving the cursor is separate, so a problem finding the next
    // board is never reported as a result that failed to save; it is
    // logged, and the cursor stays where it was.
    if (!mounted) return;
    setState(() {});
    try {
      advance(row.game.id, white, outcome, order: order);
    } catch (error, stack) {
      Diagnostics.record(
        'advance cursor',
        'failed',
        context: {'game': row.game.id},
        error: error,
        stack: stack,
      );
    }
  }

  /// Shows round [n], or the current round when [n] is the latest.
  /// Shows round [n] of the section on screen, as when Check event points
  /// at a board there.
  void showRound(int n) {
    final rounds = sections.expand((s) => s.rounds).map((r) => r.number);
    if (rounds.contains(n)) pickRound(n, rounds.reduce(math.max));
  }

  void pickRound(int? n, int latest) {
    setState(() => selection.pick(n, latest));
    WidgetsBinding.instance.addPostFrameCallback((_) => focusFirst());
  }

  /// What the grid makes of [event] on a box for White ([white]) or Black,
  /// on a board whose result is [current].
  static GridKeyPress _gridKeyPress(
    KeyEvent event, {
    required bool white,
    required Outcome current,
  }) => GridKeyPress(
    // By position on a keyboard layout without Latin letters.
    switch (commandKey(event)) {
      LogicalKeyboardKey.arrowUp => GridKey.up,
      LogicalKeyboardKey.arrowDown => GridKey.down,
      LogicalKeyboardKey.arrowLeft => GridKey.left,
      LogicalKeyboardKey.arrowRight => GridKey.right,
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter => GridKey.enter,
      LogicalKeyboardKey.keyA => GridKey.assume,
      LogicalKeyboardKey.space => GridKey.details,
      LogicalKeyboardKey.f2 => GridKey.correct,
      LogicalKeyboardKey.delete ||
      LogicalKeyboardKey.backspace => GridKey.clear,
      _ => GridKey.other,
    },
    release: event is KeyUpEvent,
    repeat: event is KeyRepeatEvent,
    modified:
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed,
    shift: HardwareKeyboard.instance.isShiftPressed,
    outcome: resultFromKey(event, white: white, current: current),
    drawAttempt: isDrawAttempt(event),
    printable: (event.character ?? '').trim().isNotEmpty,
  );

  /// A key pressed on a score box. While the cursor is on its way to another
  /// box the key is for that one, and on its way off the boards for none: a
  /// key typed ahead of the screen never changes the board being left. The
  /// board is looked up as it is now, not as it was last drawn.
  KeyEventResult keyAt(String gameId, bool white, KeyEvent event) {
    if (_resting || escapesSearch(event)) return KeyEventResult.handled;
    if (_aim case final to?) {
      gameId = to.game;
      white = to.white;
    }
    final row = rows().where((r) => r.game.id == gameId).firstOrNull;
    return row == null ? KeyEventResult.handled : onKey(row, white, event);
  }

  KeyEventResult onKey(BoardRow row, bool white, KeyEvent event) {
    final g = row.game;
    final action = gridKeyAction(
      _gridKeyPress(event, white: white, current: g.outcome),
      busy: busy,
      locked: selection.locked(row),
      current: g.outcome,
    );
    switch (action) {
      case GridKeyIgnored():
        return KeyEventResult.ignored;
      case GridKeySwallowed():
        break;
      case GridMoveBoard(:final by):
        step(g.id, white, by);
      case GridSkip(:final by):
        skip(row, by);
      case GridMoveSide(white: final toWhite):
        focusBox(g.id, toWhite);
      case GridAssume():
        assume(g.id);
      case GridShowPlayer():
        showPlayer(white ? g.white : g.black);
      case GridCorrect():
        // The review opens beside the table.
        openResultCorrection(context, c, g.id, white: white);
      case GridRefuse(:final draw):
        setState(() {
          invalidKey = true;
          drawHint = draw;
        });
      case GridEnter(:final outcome, :final clearsHint):
        if (clearsHint && invalidKey) setState(() => invalidKey = false);
        enter(row, outcome, white: white);
    }
    return KeyEventResult.handled;
  }

  void assume(String gameId) {
    if (!applyCardEdits()) return;
    setState(() {
      Dock.maybeOf(context)?.claim(panelOwner);
      assumeFor = gameId;
      openPlayerId = null;
      repairing = false;
    });
  }

  /// Opens re-pairing beside the boards. The reason starts as the
  /// withdrawal that usually prompts it, for the director to change.
  void openRepair(Round round) {
    if (!applyCardEdits()) return;
    if (repairReason.text.trim().isEmpty) {
      if (suggestedRepairReason(round, c.event!) case final reason?) {
        repairReason.text = reason;
      }
    }
    setState(() {
      Dock.maybeOf(context)?.claim(panelOwner);
      repairing = true;
      assumeFor = null;
      openPlayerId = null;
      stopSwapping();
    });
  }

  void closeRepair() {
    Dock.maybeOf(context)?.close();
    setState(() => repairing = false);
  }

  /// Re-pair round is working: the engine runs off the UI thread.
  bool repairingRound = false;

  /// Pairs the round on screen again from the entries as they are now.
  /// Applied at once; the notice offers Undo.
  Future<void> repairRound(Section section, {bool flipColors = false}) async {
    if (repairingRound || !applyCardEdits()) return;
    final old = section.rounds.last;
    // A flip pairs every section's round 1 again; the notice names the
    // others, whose boards are not on screen.
    final firsts = {
      for (final x in c.event!.sections)
        if (x.id != section.id && x.rounds.isNotEmpty)
          x.id: x.rounds.first.revision,
    };
    setState(() {
      repairingRound = true;
      stopSwapping();
    });
    try {
      final round = await c.repairRound(section.id, flipColors: flipColors);
      if (!mounted) return;
      // The same pairings again: nothing was saved, so there is nothing to
      // review and nothing for Undo to take back.
      if (round.revision == old.revision) {
        showNotice(context, c, repairedNotice(c.event!, old, round));
        return;
      }
      widget.onRepaired?.call(section.id, round);
      showUndoNotice(
        context,
        c,
        flipColors
            ? flippedNotice(
                c.event!,
                round,
                also: [
                  for (final x in c.event!.sections)
                    if (firsts.containsKey(x.id) &&
                        x.rounds.isNotEmpty &&
                        x.rounds.first.revision != firsts[x.id])
                      x.name,
                ],
              )
            : repairedNotice(c.event!, old, round),
      );
    } catch (error) {
      if (mounted) showFailure(context, error);
    } finally {
      if (mounted) setState(() => repairingRound = false);
    }
  }

  /// Whether [round] is [section]'s latest, saved and not started. A quad's
  /// rounds still to come are shown before they are saved.
  bool canUnpair(Section section, Round round) {
    final s = c.event!.sections.where((s) => s.id == section.id).firstOrNull;
    return s != null &&
        s.format != Format.knockout &&
        !s.sideGames &&
        s.rounds.length == round.number &&
        unplayedRounds(s) > 0;
  }

  /// Takes the round on screen back to before Create pairings, with Undo.
  void unpairRound(Section section) {
    if (!applyCardEdits()) return;
    try {
      final number = c.event!.sections
          .firstWhere((s) => s.id == section.id)
          .rounds
          .length;
      c.unpairRound(section.id);
      setState(() {
        stopSwapping();
      });
      showUndoNotice(context, c, 'Unpaired ${section.name} round $number.');
    } catch (error) {
      showFailure(context, error);
    }
  }

  void closeAssume() {
    Dock.maybeOf(context)?.close();
    setState(() => assumeFor = null);
  }

  /// First click picks a player; the second swaps the two, saved as a new
  /// pairing revision. Two players on one board swap colours.
  void pickSwap(String id) {
    settle();
    final next = pickForSwap(swapPick, id);
    setState(() {
      swapPick = next.pick;
      swapProblem = null;
    });
    final a = next.swapWith;
    if (a == null) return;
    final e = c.event!, s = sections.single;
    final r = s.rounds.firstWhere((r) => r.number == swapRound);
    final (:games, :byes) = swapInRound(r, a, id);
    try {
      c.replacePairing(
        s.id,
        r.number,
        games,
        'Swapped ${e.player(a).name} and ${e.player(id).name}',
        byes: byes,
      );
    } on TournamentException catch (error) {
      // Said where the director is looking, and gone at the next click.
      setState(() => swapProblem = error.message);
    } catch (error) {
      showFailure(context, error);
    }
  }

  void withdraw(String id) {
    try {
      final done = applyStatus(c, StatusAction.withdraw, [id]);
      showUndoNotice(context, c, done.message);
    } catch (error) {
      if (mounted) showFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = c.event!;
    // A ladder has no rounds to show: its own view records challenge games.
    if (e.sections.where((s) => s.id == widget.sectionId).firstOrNull
        case final ladder? when ladder.format == Format.ladder) {
      return LadderView(controller: c, section: ladder);
    }
    final roundNumbers =
        sections.expand((s) => s.rounds).map((r) => r.number).toSet().toList()
          ..sort();
    selection.keepWithin(roundNumbers);
    final shown = selection.shownOf(sections);
    final all = rows(), visible = visibleRows();
    // Tab enters the grid at the active box, or the first board missing a
    // result; every other box is reached with the arrows.
    entryBox = entryBoxFor(visible, activeBox, focused: boxes.hasFocus);
    // The board under the cursor is leaving the sheet, as when Missing only
    // is turned on.
    if (boxes.focusedKey case final box?
        when !visible.any((r) => r.game.id == gameOfBox(box))) {
      if (answered == gameOfBox(box)) {
        // The website entered it while a slip for it may be half typed: the
        // cursor waits, so that key never lands on another board.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && cursorFree) dropFocus(context);
        });
      } else {
        settle();
      }
    }
    answered = null;
    // Boxes of games no longer listed (earlier rounds, filtered boards) are
    // freed; they are made again if their games come back.
    boxes.retainOnly({
      for (final r in visible) ...[
        boxKey(r.game.id, true),
        boxKey(r.game.id, false),
      ],
    });
    // Any earlier Swiss round on screen: its boards are read-only, while
    // other sections' boards beside it stay open for entry.
    final viewingPast = shown.any((x) => isEarlierRound(x.$1, x.$2));
    final player = e.players.where((p) => p.id == openPlayerId).firstOrNull;
    if (assumeFor != null && !all.any((r) => r.game.id == assumeFor)) {
      assumeFor = null;
    }
    final repair = repairableRound(shown, singleSection: !everySection);
    if (repair == null) repairing = false;
    final whole = wholeRoundRepairable(shown, singleSection: !everySection);
    final single = everySection ? null : shown.singleOrNull;
    // Boards with a result keep their players; the rest can still be edited.
    final swappable = viewingPast || single == null
        ? const <String>{}
        : swappablePlayers(single.$2);
    if (swappable.isEmpty || single!.$2.number != swapRound) stopSwapping();
    // A result on the picked player's board takes them out of the edit.
    if (swapPick case final id? when !swappable.contains(id)) {
      swapPick = null;
    }
    final concerns = swapping
        ? pairingConcerns(e, single!.$1, single.$2.number)
        : const <CheckFinding>[];
    final heading = roundHeading(
      shown,
      sections,
      all,
      showAllRounds: selection.showAllRounds,
    );
    // An earlier round says so in words beside its title; the way in
    // (Correct a result) and out (Done correcting) is in the toolbar.
    final pastStatus = viewingPast
        ? _PastStatus(
            correcting: selection.correcting,
            nudged: selection.nudged,
            what: readOnlyText(
              shown,
              everySection: everySection,
              showAllRounds: selection.showAllRounds,
            ),
          )
        : null;
    final boardHeading = _RoundLine(
      title: heading.title,
      facts: heading.facts,
      mostBoards: mostBoards(sections),
      pastStatus: pastStatus,
      // Bughouse pairs partnerships: form them here before round 1.
      partners: heading.numbers.isEmpty
          ? sections
                .where((s) => s.format == Format.bughouse && s.rounds.isEmpty)
                .firstOrNull
          : null,
      onPartners: (s) => showBughousePartners(context, c, sectionId: s.id),
      roundNumbers: roundNumbers,
      // Quads list their whole schedule beside a Swiss section's round, and
      // Swiss sections can be a round apart: no one round is on screen then.
      selectedRound:
          sections.any(selection.allRoundsOf) ||
              {
                    for (final (s, r) in shown)
                      if (!hasFixedQuadSchedule(s)) r.number,
                  }.length >
                  1
          ? null
          : selection.selectedRound ?? roundNumbers.lastOrNull,
      showAllRounds: selection.showAllRounds,
      onPickRound: (n) => pickRound(n, roundNumbers.last),
      onShowAll: () {
        setState(selection.showAll);
        // The cursor may be on a board now far down the page: bring it up.
        WidgetsBinding.instance.addPostFrameCallback((_) => focusFirst());
      },
    );
    // Always present, so the boards start at the same height in every
    // section whether or not it has pairings yet.
    final quad = sections.where(hasFixedQuadSchedule).singleOrNull;
    final boardToolbar = _BoardToolbar(
      controller: c,
      search: jump,
      searchNode: searchNode,
      searchable: shown.isNotEmpty,
      onSearchChanged: () => setState(() {
        allEntered = false;
        searched = null;
      }),
      onSearchSubmitted: () {
        final first = firstOpenRow(visibleRows());
        // Finished boards are for one asked for, to change it: not for the
        // one just entered, nor for no search at all.
        if (first == null ||
            first.game.outcome.resolved &&
                (searchRests || jump.text.trim().isEmpty)) {
          return;
        }
        focusBox(first.game.id, true);
      },
      onSearchEscape: endSearch,
      // A finished Holland prelim offers its final from here.
      prelim: sections
          .where((s) => s.id == widget.sectionId && isHollandPrelim(s))
          .firstOrNull,
      viewingPast: viewingPast,
      correcting: selection.correcting,
      onCorrect: () => setState(selection.startCorrecting),
      onDoneCorrecting: () => setState(selection.stopCorrecting),
      onEditPairings: (quad != null || swappable.isNotEmpty) && !swapping
          ? quad != null
                ? () => showQuadPairingsEditor(context, c, sectionId: quad.id)
                : () => startSwapping(single!.$1, single.$2)
          : null,
      editing: !swapping
          ? null
          : _SwapBar(
              picked: swapPick == null ? null : e.player(swapPick!).name,
              problem: swapProblem,
              someStarted:
                  single!.$2.games.isNotEmpty &&
                  single.$2.games.any((g) => !swappable.contains(g.white)),
              concerns: [
                for (final f in concerns)
                  // The section is the one on screen.
                  f.message.replaceFirst('${single.$1.name}: ', ''),
              ],
              onDone: () {
                setState(stopSwapping);
                settle();
              },
            ),
      chooseTab: everySection && shown.isNotEmpty,
      onChangeClosed: settle,
      repair: repair,
      onRepair:
          repair == null ||
              repair.boards.isEmpty &&
                  !lateEntriesCanPlay(
                    e,
                    repair.round,
                    lateEntries(e, repair.round).length,
                  )
          ? null
          : () => openRepair(repair.round),
      onRepairRound: viewingPast || whole == null
          ? null
          : () => repairRound(whole),
      onFlipColors:
          viewingPast || whole == null || whole.rounds.last.number != 1
          ? null
          : () => repairRound(whole, flipColors: true),
      onUnpair:
          viewingPast || single == null || !canUnpair(single.$1, single.$2)
          ? null
          : () => unpairRound(single.$1),
      repairingRound: repairingRound,
      missingOnly: missingOnly,
      onMissingOnly: shown.isEmpty
          ? null
          : (v) {
              setState(
                () => c.workspaceState.write('pairings-missing-only', '$v'),
              );
              // The cursor's board may be gone from the list, or far down a
              // longer one.
              settle();
            },
      // Always there, greyed until the boards are, so pairing the round
      // does not reflow the toolbar.
      live: widget.liveResults,
      printTooltip: sections.every(hasFixedQuadSchedule)
          ? 'Print pairings and result sheets'
          : selection.showAllRounds
          ? 'Print pairings and result sheets for the current round'
          : 'Print pairings and result sheets for this round',
      onPrint: shown.isEmpty ? null : printRound,
    );
    // Notices belong to the boards, so they sit in the boards pane and never
    // push the crosstable beside it down.
    final notices = [
      if (widget.liveResults case final live? when live.shown)
        LiveResultsStrip(live: live, controller: c),
      for (final s in sections)
        if (c.quadScheduleIssues[s.id] case final issue?)
          _ScheduleIssue(
            sectionId: s.id,
            text: everySection ? '${s.name}: $issue' : issue,
          ),
    ];
    // Under the boards, so a withdrawal never pushes them down.
    final withdrawn = repair == null
        ? const <(String, int)>[]
        : withdrawnOnUnstarted(repair.round, e);
    if (allEntered && !visible.every((r) => r.game.outcome.resolved)) {
      allEntered = false;
    }
    // No boards drawn unless the table below is: a jump must not use
    // positions from the last sheet drawn.
    _sheet = SheetLayout.empty;
    final noBoards = visible.isEmpty && !shown.any((x) => x.$2.byes.isNotEmpty);
    final _BoardSheet boardTable;
    if (roundNumbers.isEmpty) {
      boardTable = (_) => _BlankSheet(
        event: e,
        sections: sections.toList(),
        everySection: everySection,
        scroll: scroll,
      );
    } else if (noBoards) {
      boardTable = (_) => _NoBoards(
        searched: jump.text.trim().isNotEmpty,
        missingOnly: missingOnly,
        allEntered: allEntered,
        doneNode: doneNode,
      );
    } else {
      boardTable = _table(
        e,
        shown,
        visible,
        swappable: swapping ? swappable : const {},
        concerns: {for (final f in concerns) ...f.players},
      );
    }
    return PlayerDetailsLayout(
      expandContent: true,
      panel:
          Dock.maybeOf(context) != null &&
              Dock.maybeOf(context)!.id != panelOwner
          ? null
          : assumeFor != null
          ? _AssumePanel(
              controller: c,
              gameId: assumeFor!,
              onClose: closeAssume,
            )
          : repairing
          ? RepairPanel(
              key: ValueKey('repair-${repair!.section.id}'),
              controller: c,
              sectionId: repair.section.id,
              reason: repairReason,
              kept: repairKept,
              late: repairLate,
              onClose: closeRepair,
            )
          : player == null
          ? null
          : PlayerPanel(
              key: panel,
              controller: c,
              player: player,
              focusField: openFocus,
              onClose: () => showPlayer(null),
            ),
      child: e.players.isEmpty || sections.isEmpty
          ? _NothingToPair(
              noPlayers: e.players.isEmpty,
              noSections: sections.isEmpty,
              action: e.players.isEmpty
                  ? widget.onAddPlayers
                  : widget.onNewSection,
            )
          : _PairingsLayout(
              sectionId: widget.sectionId,
              controller: c,
              onPlayer: showPlayer,
              round: selection.showAllRounds ? null : selection.selectedRound,
              crosstableHeading: crosstableHeading,
              stackedScroll: stackedScroll,
              boardHeading: boardHeading,
              boardToolbar: boardToolbar,
              notices: notices,
              boardTable: boardTable,
              // Not in an earlier round, where nothing can be typed.
              legend: all.every(selection.locked)
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (withdrawn.isNotEmpty)
                          _WithdrawnNotice(
                            gone: withdrawn,
                            onRepair: repairing
                                ? null
                                : () => openRepair(repair!.round),
                          ),
                        _legend(all, visible),
                      ],
                    ),
            ),
    );
  }

  /// The boards on their sheet, with one column header that stays put while
  /// they scroll under it, and the keys below.
  /// While swapping, the players in [swappable] are framed to be picked and
  /// those in [concerns] are marked.
  _BoardSheet _table(
    Event e,
    List<(Section, Round)> shown,
    List<BoardRow> visible, {
    required Set<String> swappable,
    required Set<String> concerns,
  }) {
    final layout = layoutSheet(
      event: e,
      shown: shown,
      visible: visible,
      selection: selection,
      everySection: everySection,
      missingOnly: missingOnly,
      query: jump.text,
      heldGroups: swapGroups,
    );
    // Builders, not rows: the list makes only the rows on screen.
    final items = <WidgetBuilder>[
      for (final item in layout.items)
        switch (item) {
          SheetHeading(:final section, :final round) => (_) => _SectionHeading(
            section: section,
            round: round,
            allRounds: selection.allRoundsOf(section),
          ),
          SheetScoreGroup(:final points) => (_) => _ScoreGroup(points: points),
          SheetBoard(:final row, :final before) => (_) => _kept.keep(
            row.game.id,
            _rowFacts(e, row, before, swappable, concerns, entryBox),
            () => _GameRow(
              controller: c,
              row: row,
              before: before,
              locked: selection.locked(row),
              past: isEarlierRound(row.section, row.round),
              swappable: swappable,
              swapPick: swapPick,
              concerns: concerns,
              entryBox: entryBox,
              whiteBox: _scoreBox(row, white: true),
              blackBox: _scoreBox(row, white: false),
              onTap: () => clickBoard(row.game.id),
              onShowPlayer: showPlayer,
              onMenu: showMenuOf,
              onPickSwap: pickSwap,
              onWithdraw: withdraw,
            ),
          ),
          SheetBye(:final bye, :final round, :final every) => (_) => _ByeRow(
            controller: c,
            bye: bye,
            player: e.player(bye.player),
            round: round,
            every: every,
            swapping: swappable.contains(bye.player),
            picked: swapPick == bye.player,
            concern: concerns.contains(bye.player),
            onPickSwap: pickSwap,
            onShowPlayer: showPlayer,
            onMenu: showMenuOf,
          ),
        },
    ];
    _sheet = layout;
    return (footer) =>
        _BoardFrame(scroll: scroll, items: items, footer: footer);
  }

  /// One player's score box on [row]. Its focus node is made as the row is
  /// built, and only the box Tab enters at is in the traversal order.
  Widget _scoreBox(BoardRow row, {required bool white}) {
    final g = row.game;
    return _ScoreBox(
      controller: c,
      row: row,
      white: white,
      node: box(g.id, white),
      locked: selection.locked(row),
      entry: boxKey(g.id, white) == entryBox,
      onKey: (event) => keyAt(g.id, white, event),
      onFocusChange: () => setState(() {}),
      onTap: () => focusBox(g.id, white),
      onMenu: showMenuOf,
    );
  }

  /// Under the boards: the keys, or that every result is in, unless the
  /// cursor is on a box to change one. [all]: with the boards a search hides.
  Widget _legend(List<BoardRow> all, List<BoardRow> visible) {
    final focused = boxes[activeBox]?.hasFocus == true;
    final row = !focused
        ? null
        : visible
              .where(
                (r) =>
                    activeBox == boxKey(r.game.id, true) ||
                    activeBox == boxKey(r.game.id, false),
              )
              .firstOrNull;
    final white = activeBox?.endsWith('-w') ?? true;
    final locked = row != null && selection.locked(row);
    final every = all.every((r) => r.game.outcome.resolved);
    return _Legend(
      line: row == null
          ? null
          : entryContext(
              row,
              c.event!,
              everySection: everySection,
              locked: locked,
              white: white,
            ),
      entered: allEntered || (every && !focused)
          ? _AllEntered(doneNode: doneNode, every: every)
          : null,
      invalidKey: invalidKey,
      drawHint: drawHint,
      forfeitHint: row != null && !locked && isForfeit(row.game.outcome)
          ? forfeitKeyHint(row.game.outcome, white: white)
          : null,
    );
  }
}

/// Pairs again the boards of a section's latest round that have not
/// started, as after a player withdrew once pairings were posted (rule
/// 29G3). Docked beside the boards. A board with a result or a pairing
/// assumption is kept as it is. Every other board starts ticked, to be
/// paired again without withdrawn players; the director unticks any to leave
/// as it is, such as one already playing. Late entries sitting the round out
/// are ticked too, to join them or to play each other or the player with the
/// bye. Afterwards the panel says what changed, with Undo.
class RepairPanel extends StatefulWidget {
  const RepairPanel({
    required this.controller,
    required this.sectionId,
    required this.reason,
    required this.kept,
    required this.late,
    required this.onClose,
    super.key,
  });
  final TournamentController controller;
  final String sectionId;

  /// Why the posted pairing is changing. Owned by the view, like
  /// [kept], so closing the panel keeps what was entered.
  final TextEditingController reason;

  /// Boards without a result that the director leaves as they are.
  final Set<int> kept;

  /// Late entries the director ticked or unticked, by player. The rest are
  /// ticked unless they had asked for the bye.
  final Map<String, bool> late;
  final VoidCallback onClose;
  @override
  State<RepairPanel> createState() => _RepairPanelState();
}

class _RepairPanelState extends State<RepairPanel> {
  TournamentController get c => widget.controller;
  String? error;

  /// What was re-paired, so the panel can confirm it and offer Undo.
  ({
    int round,
    int boards,
    int kept,
    List<String> changes,
    List<String> notes,
    String reason,
    int head,
  })?
  saved;

  @override
  void initState() {
    super.initState();
    widget.reason.addListener(changed);
    c.addListener(changed);
  }

  @override
  void dispose() {
    widget.reason.removeListener(changed);
    c.removeListener(changed);
    super.dispose();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  Round? get round => c.event?.sections
      .where((s) => s.id == widget.sectionId)
      .firstOrNull
      ?.rounds
      .lastOrNull;

  bool lateTicked(ByeAward b) =>
      widget.late[b.player] ?? b.reason == lateEntryBye;

  void apply(Round round, List<int> redo, List<ByeAward> late) {
    final e = c.event!;
    final boards = round.games.map((g) => g.board).toSet();
    final hadBye = {for (final b in round.byes) b.player};
    final reason = widget.reason.text.trim();
    try {
      final notes = c.repairUnstarted(
        widget.sectionId,
        [
          for (final g in round.games)
            if (!redo.contains(g.board)) g.id,
        ],
        reason,
        late: {for (final b in late) b.player},
      );
      final now = this.round!;
      String lateNow(ByeAward b) {
        final name = e.player(b.player).name;
        final game = now.games
            .where((g) => g.white == b.player || g.black == b.player)
            .firstOrNull;
        return game == null
            ? '$name still sits the round out.'
            : '$name is on board ${game.board}.';
      }

      setState(() {
        saved = (
          round: round.number,
          boards: redo.length,
          kept: boards.length - redo.length,
          changes: [
            for (final b in late) lateNow(b),
            for (final b in now.byes)
              if (!hadBye.contains(b.player) && !e.player(b.player).withdrawn)
                '${e.player(b.player).name} now has a bye (${pointsText(b.points)}).',
          ],
          notes: notes,
          reason: reason,
          head: c.graph.head!,
        );
        error = null;
      });
      widget.kept.clear();
      widget.late.clear();
      widget.reason.clear();
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  void undoSaved() {
    final done = saved;
    if (done == null || c.graph.head != done.head) return;
    try {
      c.undo();
      setState(() => saved = null);
      widget.reason.text = done.reason;
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (saved != null) return _savedState(context);
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final e = c.event!, r = round;
    final open = r == null ? const <int>[] : r.unstartedBoards;
    final late = r == null ? const <ByeAward>[] : lateEntries(e, r);
    if (r == null || open.isEmpty && late.isEmpty) {
      return SidePanel(
        title: 'Re-pair unstarted boards',
        onClose: widget.onClose,
        children: const [
          Text(
            'Every board of this round has a result or has started, so there is nothing to pair again.',
          ),
        ],
      );
    }
    bool withdrawn(int board) => r.games.any(
      (g) =>
          g.board == board &&
          (e.player(g.white).withdrawn || e.player(g.black).withdrawn),
    );
    // A board with a withdrawn player cannot be kept waiting.
    final redo = [
      for (final b in open)
        if (!widget.kept.contains(b) || withdrawn(b)) b,
    ];
    final joining = late.where(lateTicked).toList();
    final why = redo.isEmpty && joining.isEmpty
        ? 'Tick the boards to pair again.'
        : redo.isEmpty && !lateEntriesCanPlay(e, r, joining.length)
        ? 'Nobody is free to play: tick a board too.'
        : widget.reason.text.trim().isEmpty
        ? 'Say why the pairings are changing.'
        : null;
    void commit() {
      if (why == null) apply(r, redo, joining);
    }

    final action = redo.isEmpty
        ? 'Pair late entries'
        : redo.length == 1
        ? 'Re-pair 1 board'
        : 'Re-pair ${redo.length} boards';
    return KeyedSubtree(
      key: const ValueKey('repair-panel'),
      child: SidePanel(
        title: 'Re-pair unstarted boards',
        onClose: widget.onClose,
        footer: [
          if (error != null)
            Row(
              key: const ValueKey('repair-error'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 20, color: colors.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(error!, style: TextStyle(color: colors.error)),
                ),
              ],
            )
          else
            // Its line stays, so typing the reason moves nothing.
            Text(why ?? ' ', style: muted),
          const SizedBox(height: 8),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): commit,
              const SingleActivator(LogicalKeyboardKey.numpadEnter): commit,
            },
            child: TextField(
              key: const ValueKey('repair-reason'),
              autofocus: true,
              controller: widget.reason,
              decoration: const InputDecoration(
                labelText: 'Reason',
                helperText: 'Printed with this round\'s pairings',
              ),
              minLines: 1,
              maxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('apply-repair'),
            onPressed: why == null ? commit : null,
            child: Text(action),
          ),
        ],
        children: [
          Text('Round ${r.number}', style: muted),
          const SizedBox(height: 4),
          Text(
            key: const ValueKey('repair-summary'),
            'The boards ticked are paired again among themselves, without '
            'withdrawn players. Every other board stays as it is.'
            '${r.byes.any((b) => b.allocated) ? ' The player with the bye joins them, so the bye may change.' : ''}'
            '${late.isEmpty ? '' : ' The late entries ticked join them too.'}',
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Boards to pair again',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              TextButton(
                key: const ValueKey('repair-all'),
                onPressed:
                    redo.length == open.length && joining.length == late.length
                    ? null
                    : () => setState(() {
                        widget.kept.clear();
                        for (final b in late) {
                          widget.late[b.player] = true;
                        }
                      }),
                child: const Text('All'),
              ),
              TextButton(
                key: const ValueKey('repair-none'),
                // A board with a withdrawn player stays ticked.
                onPressed: redo.every(withdrawn) && joining.isEmpty
                    ? null
                    : () => setState(() {
                        widget.kept.addAll(open);
                        for (final b in late) {
                          widget.late[b.player] = false;
                        }
                      }),
                child: const Text('None'),
              ),
            ],
          ),
          Text(
            'Untick any that are already playing or that should stay. '
            'Boards with a result are not listed.',
            style: muted,
          ),
          const SizedBox(height: 8),
          for (final b in late)
            _tickRow(
              context,
              key: ValueKey('repair-late-${b.player}'),
              ticked: lateTicked(b),
              onTick: (on) => setState(() => widget.late[b.player] = on),
              label: 'Pair late entry ${e.player(b.player).name}',
              text: 'Late: ${e.player(b.player).name}',
              note: b.reason == lateEntryBye ? null : 'Asked for this bye.',
            ),
          for (final b in open)
            _waitingBoard(context, r, b, withdrawn: withdrawn(b)),
        ],
      ),
    );
  }

  /// One board without a result: who is on it, and whether to pair it again.
  Widget _waitingBoard(
    BuildContext context,
    Round r,
    int board, {
    required bool withdrawn,
  }) {
    final e = c.event!;
    final g = r.games.firstWhere((g) => g.board == board);
    final white = e.player(g.white), black = e.player(g.black);
    final gone = [
      for (final p in [white, black])
        if (p.withdrawn) p.name,
    ];
    return _tickRow(
      context,
      key: ValueKey('repair-board-$board'),
      ticked: withdrawn || !widget.kept.contains(board),
      onTick: withdrawn
          ? null
          : (on) => setState(
              () => on ? widget.kept.remove(board) : widget.kept.add(board),
            ),
      label: 'Pair board $board again',
      text: 'Board $board · ${white.name} – ${black.name}',
      note: gone.isEmpty
          ? null
          : '${gone.join('; ')} withdrew, so this board is paired again.',
    );
  }

  /// A line of the list; one with no [onTick] stays as it is.
  Widget _tickRow(
    BuildContext context, {
    required Key key,
    required bool ticked,
    required ValueChanged<bool>? onTick,
    required String label,
    required String text,
    String? note,
  }) {
    return InkWell(
      onTap: onTick == null ? null : () => onTick(!ticked),
      canRequestFocus: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PlainCheckbox(
              key: key,
              value: ticked,
              label: label,
              onChanged: onTick == null ? null : (v) => onTick(v ?? false),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text),
                    if (note != null)
                      Text(
                        note,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _savedState(BuildContext context) {
    final done = saved!, colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    // The decisions a director checks come first; routine notes follow.
    final review = [
      for (final line in done.notes)
        if (PairingReview.of(line) != null) line,
    ];
    final routine = [
      for (final line in done.notes)
        if (PairingReview.of(line) == null) line,
    ];
    const most = 8;
    return KeyedSubtree(
      key: const ValueKey('repair-saved'),
      child: SidePanel(
        title: 'Round ${done.round} re-paired',
        onClose: widget.onClose,
        footer: [
          if (error != null) ...[
            Text(error!, style: TextStyle(color: colors.error)),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              if (c.graph.head == done.head)
                OutlinedButton.icon(
                  key: const ValueKey('repair-undo'),
                  onPressed: undoSaved,
                  icon: const Icon(Icons.undo),
                  label: const Text('Undo'),
                ),
              const Spacer(),
              OutlinedButton(
                key: const ValueKey('repair-done'),
                onPressed: widget.onClose,
                child: const Text('Done'),
              ),
            ],
          ),
        ],
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 20,
                color: colors.onSurface,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${switch (done.boards) {
                    0 => '',
                    1 => '1 board was paired again; ',
                    final n => '$n boards were paired again; ',
                  }}'
                  '${done.kept == 1 ? '1 board was' : '${done.kept} boards were'} kept.',
                ),
              ),
            ],
          ),
          for (final line in [...done.changes, ...review]) ...[
            const SizedBox(height: 8),
            Text(line),
          ],
          const SizedBox(height: 12),
          Text(
            'Reprint the pairings and result sheets for this round. Copies already posted show the old boards.',
            style: muted,
          ),
          if (routine.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Pairing notes',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final line in routine.take(most)) ...[
              const SizedBox(height: 4),
              Text(line, style: muted),
            ],
            if (routine.length > most) ...[
              const SizedBox(height: 4),
              Text('And ${routine.length - most} more.', style: muted),
            ],
          ],
        ],
      ),
    );
  }
}
