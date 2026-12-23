// Results typed faster than the screen draws: several keys arrive between two
// frames. Every key must count, for the board it was meant for, and none may
// change a board already entered.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';

import 'result_cursor_test.dart' show box, focused, openPairings, paired;

const _keys = [
  (LogicalKeyboardKey.digit1, Outcome.whiteWin),
  (LogicalKeyboardKey.digit0, Outcome.blackWin),
  (LogicalKeyboardKey.keyD, Outcome.draw),
];

void main() {
  List<Game> games(TournamentController c) =>
      c.event!.sections.single.rounds.last.games;
  Finder score(Game g) => find.byKey(ValueKey('score-${g.id}-w'));

  /// A cell far down the crosstable has the cursor first, so a lost cursor
  /// would fall back to it.
  Future<Game> cellThenBoard(
    WidgetTester tester,
    TournamentController c,
  ) async {
    final cell = find
        .byWidgetPredicate(
          (w) => switch (w.key) {
            ValueKey<String>(:final value) => value.startsWith(
              'standing-score-',
            ),
            _ => false,
          },
        )
        .hitTestable()
        .last;
    final key = (tester.widget(cell).key! as ValueKey<String>).value;
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(focused(), isNot(startsWith('score ')));
    await tester.tap(score(games(c).first));
    await tester.pumpAndSettle();
    return games(c).firstWhere((g) => key.contains(g.id));
  }

  for (final burst in [1, 2, 3, 5, 12]) {
    testWidgets('$burst keys to a frame enter every board in order', (
      tester,
    ) async {
      final c = await paired(tester, n: 80);
      await openPairings(tester, c);
      await cellThenBoard(tester, c);
      final n = games(c).length;
      for (var i = 0; i < n; i++) {
        await tester.sendKeyEvent(_keys[i % 3].$1);
        if (i % burst == burst - 1) await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        [for (final g in games(c)) g.outcome],
        [for (var i = 0; i < n; i++) _keys[i % 3].$2],
      );
      // One too many changes nothing.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();
      expect(games(c).last.outcome, _keys[(n - 1) % 3].$2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a key right behind the last result changes nothing', (
    tester,
  ) async {
    final c = await paired(tester, n: 4);
    await openPairings(tester, c);
    await tester.tap(score(games(c).first));
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.keyD,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pumpAndSettle();
    expect(
      [for (final g in games(c)) g.outcome],
      [Outcome.whiteWin, Outcome.whiteWin],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('back up and retype at once replaces the board above', (
    tester,
  ) async {
    final c = await paired(tester, n: 20);
    await openPairings(tester, c);
    await tester.tap(score(games(c).first));
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.keyD,
    ]) {
      await tester.sendKeyEvent(key);
    }
    await tester.pumpAndSettle();
    expect(
      [for (final g in games(c).take(3)) g.outcome],
      [Outcome.blackWin, Outcome.draw, Outcome.unreported],
    );
    expect(focused(), box(games(c)[2]));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with its board wheeled out of sight the cursor stays on it', (
    tester,
  ) async {
    final c = await paired(tester, n: 80);
    await openPairings(tester, c);
    final cell = await cellThenBoard(tester, c);
    final first = games(c).first, second = games(c)[1];
    final at = tester.getCenter(score(first));
    await tester.sendEventToBinding(
      PointerScrollEvent(position: at, scrollDelta: const Offset(0, 3000)),
    );
    await tester.pumpAndSettle();
    expect(score(first).hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(games(c).first.outcome, Outcome.whiteWin);
    expect(
      games(c).firstWhere((g) => g.id == cell.id).outcome,
      cell.id == first.id ? Outcome.whiteWin : Outcome.unreported,
    );
    expect(focused(), box(second));
    expect(score(second).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick keys down the crosstable land in the cells below', (
    tester,
  ) async {
    final c = await paired(tester, n: 80);
    await openPairings(tester, c);
    final cells = find.byWidgetPredicate(
      (w) => switch (w.key) {
        ValueKey<String>(:final value) => value.startsWith('standing-score-'),
        _ => false,
      },
    );
    await tester.tap(cells.first);
    await tester.pumpAndSettle();
    // Top half by rating against the bottom half: each key is a new board.
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    }
    await tester.pumpAndSettle();
    expect(games(c).where((g) => g.outcome == Outcome.draw), hasLength(6));
    expect(
      games(c).where(
        (g) => g.outcome != Outcome.draw && g.outcome != Outcome.unreported,
      ),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after Re-pair round the cursor is on the first open board', (
    tester,
  ) async {
    final c = await paired(tester, n: 10);
    await openPairings(tester, c);
    c.importPlayers([
      Player(id: 'late1', name: 'Late One', rating: 1900),
      Player(id: 'late2', name: 'Late Two', rating: 1500),
    ]);
    c.movePlayers(['late1', 'late2'], c.event!.sections.single.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('change-pairings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('repair-round')));
    // The engine runs in its own isolate.
    for (var i = 0; i < 100 && games(c).length < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(games(c), hasLength(6));
    expect(focused(), box(games(c).first));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(games(c).first.outcome, Outcome.whiteWin);
    await tester.pumpWidget(const SizedBox());
  });
}
