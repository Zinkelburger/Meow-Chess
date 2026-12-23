// The one rule for the cursor on the boards: it comes to rest only on a board
// without a result, unless the director put it somewhere themselves. A cursor
// on a finished board turns the next slip into a wrong result nobody sees.
//
// The clicks here are a mouse's. Held as long as a hand often holds one, the
// page's text selection takes the focus; over at once, it does not. Both ways
// lost the cursor, each in its own way.
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/results_view.dart';
import 'package:meow_chess/ui/workspace.dart';

import 'result_cursor_test.dart' show box, focused, openPairings, paired, press;
import 'workspace_host.dart';

const one = LogicalKeyboardKey.digit1, zero = LogicalKeyboardKey.digit0;
const escape = LogicalKeyboardKey.escape;

/// Whether [click] is over at once.
var quick = false;

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> click(
  WidgetTester tester,
  Finder target, {
  int buttons = kPrimaryButton,
}) async {
  final mouse = await tester.startGesture(
    tester.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
  );
  await tester.pump(Duration(milliseconds: quick ? 20 : 150));
  await mouse.up();
  await tester.pumpAndSettle();
}

Future<void> rightClick(WidgetTester tester, Finder target) =>
    click(tester, target, buttons: kSecondaryMouseButton);

/// Lets work that runs off the page finish, until [done].
Future<void> until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(done(), isTrue, reason: 'the work finished');
}

Future<void> change(WidgetTester tester, String item) async {
  await click(tester, k('change-pairings'));
  await click(tester, k(item));
}

List<Game> games(TournamentController c, [int section = 0]) =>
    [...c.event!.sections[section].rounds.last.games]
      ..sort((a, b) => a.board.compareTo(b.board));

Finder scoreBox(Game g) => k('score-${g.id}-w');
Finder name(Game g, String id) => k('round-player-${g.id}-$id');

Object? dock(WidgetTester tester) =>
    tester.state<WorkspaceState>(find.byType(Workspace)).dock.id;

/// Without a digit, so that a board's number finds only that board.
String letter(int i) => 'Player ${String.fromCharCode(65 + i)}';

void main() {
  setUp(() => quick = false);

  /// Boards 1 and 2 finished, board 1 last, with the cursor on board 3.
  Future<TournamentController> started(
    WidgetTester tester, {
    int sections = 1,
  }) async {
    final c = await paired(tester, sections: sections);
    await openPairings(tester, c);
    await click(tester, scoreBox(games(c)[1]));
    await press(tester, one);
    await click(tester, scoreBox(games(c)[0]));
    await press(tester, one);
    expect(focused(), box(games(c)[2]));
    return c;
  }

  List<Outcome> outcomes(TournamentController c) => [
    for (final g in games(c)) g.outcome,
  ];

  for (final fast in [true, false]) {
    testWidgets(
      'swapping players or colors on the cursor\'s board leaves it on '
      'that board (${fast ? 'quick' : 'held'} clicks)',
      (tester) async {
        quick = fast;
        final c = await started(tester);
        await change(tester, 'edit-pairings');
        // With the other board, then within its own.
        for (final colors in [false, true]) {
          final g = games(c)[2], other = games(c)[3];
          await click(tester, name(g, g.white));
          await click(
            tester,
            colors ? name(g, g.black) : name(other, other.white),
          );
          expect(games(c)[2].white, colors ? g.black : other.white);
          expect(focused(), box(games(c)[2]), reason: 'colors: $colors');
        }
        await click(tester, k('done-swapping'));
        await press(tester, zero);
        expect(outcomes(c), [
          Outcome.whiteWin,
          Outcome.whiteWin,
          Outcome.blackWin,
          Outcome.unreported,
          Outcome.unreported,
        ]);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('re-pairing the boards not started leaves the cursor on the '
        'same board number (${fast ? 'quick' : 'held'} clicks)', (
      tester,
    ) async {
      quick = fast;
      final c = await started(tester);
      final gone = games(c)[3].black;
      c.setWithdrawn([gone], true);
      await tester.pumpAndSettle();
      await change(tester, 'repair-unstarted');
      await click(tester, k('apply-repair'));
      expect(k('repair-saved'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.keyD);
      expect(outcomes(c).take(3), [
        Outcome.whiteWin,
        Outcome.whiteWin,
        Outcome.draw,
      ]);
      // Closing the panel keeps the cursor on the board it went on to.
      expect(focused(), box(games(c)[3]));
      await press(tester, escape);
      expect(k('repair-saved'), findsNothing);
      expect(focused(), box(games(c)[3]));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (how, close) in <(String, Future<void> Function(WidgetTester))>[
    ('Esc', (t) => press(t, escape)),
    ('its close button', (t) => click(t, find.byTooltip('Close (Esc)'))),
  ]) {
    testWidgets('a panel closed with $how does not take the cursor back to '
        'where it was opened', (tester) async {
      final c = await paired(tester);
      final g = games(c);
      await openPairings(tester, c);
      await click(tester, scoreBox(g[0]));
      await chord(tester, LogicalKeyboardKey.keyH);
      expect(dock(tester), 'history');
      await click(tester, scoreBox(g[2]));
      await press(tester, one);
      expect(focused(), box(g[3]));
      await close(tester);
      expect(dock(tester), isNull);
      expect(focused(), box(g[3]));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a closed panel gives nothing back to a board scrolled away: '
      'scrolled back, it does not take the cursor', (tester) async {
    final c = await paired(tester, n: 60);
    await mountWorkspace(tester, c, size: const Size(1400, 600));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, c.event!.sections.single.id);
    final g = games(c);
    await click(tester, scoreBox(g[0]));
    await chord(tester, LogicalKeyboardKey.keyH);
    await click(tester, scoreBox(g[1]));
    final page = tester.state<ResultsViewState>(find.byType(ResultsView));
    page.scroll.jumpTo(page.scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scoreBox(g[0]), findsNothing);
    await click(tester, scoreBox(g.last));
    await press(tester, escape);
    expect(dock(tester), isNull);
    expect(focused(), box(g.last));
    page.scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(scoreBox(g[0]), findsOneWidget);
    expect(focused(), box(g.last));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a card or menu opened with the right button gives the cursor '
      'back when it closes', (tester) async {
    final c = await started(tester);
    final g = games(c);
    await rightClick(tester, name(g[2], g[2].white));
    await press(tester, escape);
    expect(find.text('Byes…'), findsNothing);
    expect(focused(), box(g[2]), reason: 'menu');
    await rightClick(tester, name(g[2], g[2].white));
    await click(tester, find.text('Byes…'));
    expect(k('panel-name'), findsOneWidget);
    await press(tester, escape);
    expect(k('panel-name'), findsNothing);
    expect(focused(), box(g[2]), reason: 'card');
    await click(tester, k('change-pairings'));
    await click(tester, k('change-pairings'));
    expect(k('edit-pairings'), findsNothing);
    await press(tester, one);
    expect(games(c)[2].outcome, Outcome.whiteWin, reason: 'Change pairings');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Unpair round and undoing it leave the cursor on a board '
      'without a result', (tester) async {
    final c = await paired(tester);
    await openPairings(tester, c);
    await click(tester, scoreBox(games(c)[2]));
    await change(tester, 'unpair-round');
    expect(c.event!.sections.single.rounds, isEmpty);
    await chord(tester, LogicalKeyboardKey.keyZ);
    await press(tester, one);
    expect(outcomes(c).where((o) => o == Outcome.whiteWin), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> combine(WidgetTester tester, String id) async {
    await click(tester, k('section-menu-$id'));
    await click(tester, menuItem('Combine sections…'));
    await tester.ensureVisible(k('combine-confirm'));
    await tester.pumpAndSettle();
    await click(tester, k('combine-confirm'));
    await until(tester, () => find.byType(CombinePanel).evaluate().isEmpty);
  }

  for (final (how, undo) in <(String, Future<void> Function(WidgetTester))>[
    ('Ctrl+Z', (t) => chord(t, LogicalKeyboardKey.keyZ)),
    ('the notice', (t) => click(t, k('undo-notice-undo'))),
  ]) {
    testWidgets('after $how takes back Combine, the next result is entered', (
      tester,
    ) async {
      final c = await paired(tester, sections: 2);
      await openPairings(tester, c, section: 'reserve');
      await combine(tester, 'reserve');
      expect(c.event!.sections, hasLength(1));
      await undo(tester);
      expect(c.event!.sections, hasLength(2));
      await press(tester, one);
      expect(
        c.event!.games.where((g) => g.outcome == Outcome.whiteWin),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('slips in any order need no mouse: the result goes back to '
      'Search, with its number selected', (tester) async {
    final c = await paired(tester, name: letter);
    final g = games(c);
    await openPairings(tester, c);
    final search = find.descendant(
      of: k('board-search'),
      matching: find.byType(EditableText),
    );
    await click(tester, search);
    EditableTextState field() => tester.state<EditableTextState>(search);
    for (final i in [3, 0, 4]) {
      expect(field().widget.focusNode.hasPrimaryFocus, isTrue);
      final selected = field().textEditingValue.selection;
      expect(
        selected.textInside(field().textEditingValue.text),
        field().textEditingValue.text,
      );
      tester.testTextInput.enterText('${g[i].board}');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(focused(), box(g[i]));
      await press(tester, i == 0 ? zero : one);
      expect(games(c)[i].outcome, i == 0 ? Outcome.blackWin : Outcome.whiteWin);
    }
    // Enter once more does not put the cursor on the board just entered.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(focused(), isNot(startsWith('score ')));
    // Ctrl+Z there takes back the result, not the number, and its board has
    // the cursor for the right one.
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(games(c)[4].outcome, Outcome.unreported);
    expect(focused(), box(g[4]));
    await press(tester, zero);
    expect(games(c)[4].outcome, Outcome.blackWin);
    expect(field().widget.focusNode.hasPrimaryFocus, isTrue);
    // Another finished board is still reached by its number, to change it.
    tester.testTextInput.enterText('${g[0].board}');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(focused(), box(g[0]));
    // Esc is still the way back to the boards.
    await press(tester, escape);
    expect(focused(), box(g[1]));
    expect(scoreBox(g[4]), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('undoing the last result after a search goes to its board, not '
      'back to Search', (tester) async {
    final c = await paired(tester, name: letter);
    final g = games(c);
    for (final g in g.skip(1)) {
      c.recordResult(g.id, Outcome.draw);
    }
    await openPairings(tester, c);
    await tester.enterText(k('board-search'), '${g[0].board}');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await press(tester, one);
    await press(tester, escape);
    expect(focused(), 'all results entered');
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(focused(), box(g[0]));
    await tester.pumpWidget(const SizedBox());
  });

  final seeds = [
    for (final s in (Platform.environment['CURSOR_SEEDS'] ?? '1 2 3').split(
      ' ',
    ))
      int.parse(s),
  ];
  for (final seed in seeds) {
    testWidgets(
      'whatever is done, a typed result never changes a board that has one '
      '(seed $seed)',
      (tester) async {
        final c = await paired(tester, sections: 2, name: letter);
        await openPairings(tester, c);
        final day = _Day(tester, c, Random(seed));
        for (var i = 0; i < 70 && await day.step(); i++) {}
        await tester.pumpWidget(const SizedBox());
      },
      timeout: const Timeout(Duration(minutes: 8)),
    );
  }
}

/// A director doing one thing after another, in no order.
class _Day {
  _Day(this.tester, this.c, this.random);
  final WidgetTester tester;
  final TournamentController c;
  final Random random;
  final done = <String>[];

  /// The board this test itself put the cursor on, while it is there.
  String? put;

  /// The website entered the board the cursor was on and the filter took it
  /// away: the cursor waits off the boards until something puts it on one.
  bool waits = false;

  String? get at => switch (focused()) {
    final label? when label.startsWith('score ') => label.split(' ')[1],
    _ => null,
  };
  Map<String, Outcome> get results => {
    for (final g in c.event!.games) g.id: g.outcome,
  };
  T pick<T>(List<T> from) => from[random.nextInt(from.length)];
  bool shown(Finder f) => f.hitTestable().evaluate().isNotEmpty;

  /// The boards on screen, all of them or those without a result.
  List<Game> boards({bool open = true}) => [
    for (final g in c.event!.games)
      if ((!open || !g.outcome.resolved) && shown(scoreBox(g))) g,
  ];
  ResultsViewState get page =>
      tester.state<ResultsViewState>(find.byType(ResultsView));
  bool get locked => page.rows().any(page.selection.locked);

  Future<void> putOn(Game g) async {
    await click(tester, scoreBox(g));
    put = g.id;
  }

  /// Checks where the cursor came to rest and types a result there. With
  /// [there], it must be on a board if one is open.
  Future<void> type({bool there = true}) async {
    String said() => 'after ${done.skip(max(0, done.length - 8)).join(', ')}';
    expect(tester.takeException(), isNull, reason: said());
    if (at != put) put = null;
    if (locked) return;
    final before = results;
    final resting = at;
    if (resting != null) waits = false;
    if (resting != null && put != resting) {
      expect(before[resting]!.resolved, isFalse, reason: 'rests ${said()}');
    }
    if (there && !waits && boards().isNotEmpty) {
      expect(resting, isNotNull, reason: 'the cursor is on a board ${said()}');
    }
    if (resting != null && before[resting]!.resolved) return;
    await press(
      tester,
      pick([one, zero, LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyF]),
    );
    final after = results;
    if (waits) expect(after, before, reason: 'waits ${said()}');
    for (final MapEntry(:key, :value) in before.entries) {
      if (value.resolved) expect(after[key], value, reason: said());
    }
    if (resting != null) {
      expect(after[resting]!.resolved, isTrue, reason: 'entered ${said()}');
    }
    if (at != put) put = null;
    if (at case final now?) {
      expect(after[now]!.resolved, isFalse, reason: 'goes on ${said()}');
    }
    done.add('typed on ${resting == null ? 'none' : boardOf(resting)}');
  }

  String boardOf(String id) =>
      c.event!.games.where((g) => g.id == id).firstOrNull?.board.toString() ??
      id;

  /// Does one thing, or says the day is over.
  Future<bool> step() async {
    quick = random.nextBool();
    if (dock(tester) != null ||
        find.byTooltip('Close (Esc)').evaluate().isNotEmpty) {
      await press(tester, escape);
    }
    if (c.event!.games.every((g) => g.outcome.resolved)) {
      if (!shown(k('pair-next-round'))) return false;
      final rounds = c.event!.sections.expand((s) => s.rounds).length;
      done.add('pair');
      await click(tester, k('pair-next-round'));
      await until(
        tester,
        () => c.event!.sections.expand((s) => s.rounds).length > rounds,
      );
      // What can only be done before a round has a result.
      if (page.widget.sectionId == null) {
        await click(tester, k('section-chip-${c.event!.sections.first.id}'));
      }
      await pick([type, merge, repair, repair])();
      return true;
    }
    final acts = <String, Future<void> Function()>{
      'type': type,
      'click': () async {
        if (boards().isEmpty) return;
        await putOn(pick(boards()));
        await type();
      },
      'arrow': () async {
        if (at == null) return;
        await press(
          tester,
          pick([LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown]),
        );
        put = at;
      },
      'swap': swap,
      'panel': panel,
      'card': card,
      'menu': menu,
      'search': search,
      'tab': () async {
        await chord(
          tester,
          pick([one, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3]),
        );
        await type();
      },
      'page': () async {
        await click(tester, k('page-players'));
        await click(tester, k('page-results'));
        await type();
      },
      'undo': () => history(LogicalKeyboardKey.keyZ),
      'redo': () => history(LogicalKeyboardKey.keyY),
      'elsewhere': () async {
        final open = boards();
        if (open.isEmpty) return;
        final (game, was) = (pick(open).id, at);
        c.recordResult(game, Outcome.draw, source: 'example.org');
        await tester.pumpAndSettle();
        // Entered on the very board the cursor waits at: it stays there, or
        // waits if the filter took the board away, and a key meant for that
        // board lands on no other.
        if (at case final here? when results[here]!.resolved) put = here;
        if (was == game && at == null) waits = true;
        await type();
      },
      'missing only': () async {
        await click(tester, find.text('Missing only'));
        await type();
      },
      'round': () async {
        final chips = find.descendant(
          of: k('round-selector'),
          matching: find.byType(ChoiceChip),
        );
        final n = chips.evaluate().length;
        if (n == 0) return;
        await click(tester, chips.at(random.nextInt(n)));
        await type();
        await click(tester, chips.at(n - 2));
        await type();
      },
      're-pair': repair,
      'merge': merge,
    };
    final next = pick(acts.keys.toList());
    done.add(next);
    await acts[next]!();
    return true;
  }

  /// Ctrl+Z or Ctrl+Y. What needs a look first opens History instead.
  Future<void> history(LogicalKeyboardKey key) async {
    // The boards on screen; a result undone on another tab leaves no cursor.
    final before = {for (final g in c.event!.games) g.id: g};
    await chord(tester, key);
    if (dock(tester) != null) {
      await press(tester, escape);
      return;
    }
    final changed = [
      for (final g in c.event!.games)
        if (before[g.id] case final was? when was.outcome != g.outcome) g,
    ];
    await type(there: changed.every((g) => shown(scoreBox(g))));
  }

  /// Opens Change pairings, where there is something to change.
  Future<bool> openChange() async {
    final button = k('change-pairings');
    if (!shown(button) ||
        tester.widget<OutlinedButton>(button).onPressed == null) {
      return false;
    }
    await click(tester, button);
    return true;
  }

  /// Closes it again with nothing chosen.
  Future<void> closeChange() async {
    await click(tester, k('change-pairings'));
    expect(k('edit-pairings'), findsNothing);
    await type();
  }

  Future<void> swap() async {
    if (!await openChange()) return;
    if (tester.widget<MenuItemButton>(k('edit-pairings')).onPressed == null) {
      return closeChange();
    }
    await click(tester, k('edit-pairings'));
    for (var i = random.nextInt(3); i >= 0 && boards().isNotEmpty; i--) {
      final a = pick(boards()), b = pick(boards());
      final first = random.nextBool() ? a.white : a.black;
      final second = a.id == b.id
          ? (first == a.white ? a.black : a.white)
          : (random.nextBool() ? b.white : b.black);
      await click(tester, name(a, first));
      await click(tester, name(b, second));
      done.add('swapped ${a.board} and ${b.board}');
      // Its players in place of others, or on the other side.
      if (random.nextBool()) await type();
    }
    if (shown(k('done-swapping'))) await click(tester, k('done-swapping'));
    await type();
  }

  Future<void> panel() async {
    final key = pick([
      LogicalKeyboardKey.keyH,
      LogicalKeyboardKey.keyL,
      LogicalKeyboardKey.f1,
    ]);
    Future<void> toggle() =>
        key == LogicalKeyboardKey.f1 ? press(tester, key) : chord(tester, key);
    await toggle();
    done.add('opened ${dock(tester)}');
    await within();
    await close(toggle);
  }

  /// With a panel open, perhaps a slip or two.
  Future<void> within() async {
    if (random.nextBool() && boards().isNotEmpty) {
      await putOn(pick(boards()));
      await type();
      if (random.nextBool()) await type();
    }
  }

  Future<void> close([Future<void> Function()? toggle]) async {
    final x = find.byTooltip('Close (Esc)');
    switch (random.nextInt(toggle == null ? 2 : 3)) {
      case 0 when shown(x):
        done.add('close button');
        await click(tester, x);
      case 2:
        done.add('toggled');
        await toggle!();
      default:
        done.add('Esc');
        await press(tester, escape);
    }
    expect(dock(tester), isNull, reason: done.join(', '));
    await type();
  }

  Future<void> card() async {
    final all = boards(open: false);
    if (all.isEmpty) return;
    final g = pick(all);
    await rightClick(tester, name(g, g.white));
    if (!shown(find.text('Byes…'))) return press(tester, escape);
    await click(tester, find.text('Byes…'));
    await within();
    await close();
  }

  Future<void> menu() async {
    final all = boards(open: false);
    if (all.isEmpty) return;
    final g = pick(all);
    await rightClick(tester, name(g, g.black));
    await press(tester, escape);
    await type();
  }

  Future<void> search() async {
    final open = boards();
    if (open.isEmpty) return;
    final g = pick(open);
    await tester.enterText(k('board-search'), '${g.board}');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    put = g.id;
    await type();
    expect(at, isNull, reason: 'back to Search');
    switch (random.nextInt(3)) {
      case 0:
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await type(there: false);
      case 1:
        // The wrong slip: taken back, and the cursor is on it.
        done.add('undone from Search');
        await chord(tester, LogicalKeyboardKey.keyZ);
        expect(at, g.id);
        expect(results[g.id]!.resolved, isFalse);
        await type();
    }
    await press(tester, escape);
    await type();
  }

  Future<void> repair() async {
    if (!await openChange()) return;
    final able = [
      for (final item in ['repair-round', 'repair-unstarted', 'unpair-round'])
        if (shown(k(item)) &&
            tester.widget<MenuItemButton>(k(item)).onPressed != null)
          item,
    ];
    if (able.isEmpty) return closeChange();
    final item = pick(able);
    done.add(item);
    await click(tester, k(item));
    switch (item) {
      case 'repair-round':
        await until(tester, () => !page.repairingRound);
        await type();
      case 'unpair-round':
        if (random.nextBool()) return history(LogicalKeyboardKey.keyZ);
        final rounds = c.event!.sections.expand((s) => s.rounds).length;
        await click(tester, k('pair-next-round'));
        await until(
          tester,
          () => c.event!.sections.expand((s) => s.rounds).length > rounds,
        );
        await type();
      default:
        await tester.enterText(k('repair-reason'), 'A player went home');
        await tester.pumpAndSettle();
        await tester.ensureVisible(k('apply-repair'));
        await click(tester, k('apply-repair'));
        if (k('repair-saved').evaluate().isEmpty) return press(tester, escape);
        await type();
        await close();
    }
  }

  /// Combine, Undo, Redo, Undo, with a slip after each.
  Future<void> merge() async {
    final id = page.widget.sectionId;
    if (id == null || c.event!.sections.length < 2) return;
    final head = c.graph.head;
    // At the end of the strip it can be out of sight.
    await tester.ensureVisible(k('section-menu-$id'));
    await tester.pumpAndSettle();
    await click(tester, k('section-menu-$id'));
    await click(tester, menuItem('Combine sections…'));
    final confirm = k('combine-confirm');
    if (confirm.evaluate().isEmpty ||
        tester.widget<FilledButton>(confirm).onPressed == null) {
      return press(tester, escape);
    }
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await click(tester, confirm);
    await until(
      tester,
      () => c.graph.head != head || k('combine-error').evaluate().isNotEmpty,
    );
    if (c.graph.head == head) return press(tester, escape);
    await type(there: false);
    while (c.graph.head != head) {
      final now = c.graph.head;
      await chord(tester, LogicalKeyboardKey.keyZ);
      if (c.graph.head == now) {
        // Needs a look first, in History: taken back there.
        c.undo(acceptLosses: true);
        await press(tester, escape);
      }
    }
    done.add('undone');
    await type();
    // Redone, when no slip above has made another history.
    if (c.canRedo) {
      done.add('redone');
      await chord(tester, LogicalKeyboardKey.keyY);
      await type(there: false);
      await chord(tester, LogicalKeyboardKey.keyZ);
      await type(there: false);
    }
  }
}
