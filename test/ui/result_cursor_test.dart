// Where the next result key lands. A slip typed on the wrong board, or from
// the wrong player's side, is a wrong result nobody sees, so every way the
// cursor can come to rest is checked by typing the key and reading the event.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

import 'workspace_host.dart';

/// One section of [n] players, or two with [n] each, round 1 paired.
Future<TournamentController> paired(
  WidgetTester tester, {
  int n = 10,
  int sections = 1,
  String Function(int)? name,
}) async {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create('Club Open');
  addTearDown(c.dispose);
  c.importPlayers([
    for (var i = 0; i < n * sections; i++)
      Player(
        id: 'p$i',
        name: name?.call(i) ?? 'Player ${i.toString().padLeft(2, '0')}',
        rating: 2000 - i * (n > 40 ? 20 : 37),
      ),
  ]);
  c.addSection('Open', Format.swiss, 4);
  if (sections == 2) {
    final open = c.event!.sections.single;
    c.change(
      'Two sections',
      c.event!.copy(
        sections: [
          open.copy(players: [for (var i = 0; i < n; i++) 'p$i']),
          Section(
            id: 'reserve',
            name: 'Reserve',
            players: [for (var i = n; i < 2 * n; i++) 'p$i'],
            format: Format.swiss,
            plannedRounds: 4,
            boardStart: n,
          ),
        ],
      ),
    );
  }
  c.post((await tester.runAsync(() => c.propose()))!);
  return c;
}

Future<void> openPairings(
  WidgetTester tester,
  TournamentController c, {
  String? section,
}) async {
  await mountWorkspace(tester, c);
  await tester.tap(find.text('Pairings').first);
  await tester.pumpAndSettle();
  await pickTab(tester, section ?? c.event!.sections.first.id);
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> tapBox(WidgetTester tester, Game g, {bool white = true}) async {
  await tester.tap(find.byKey(ValueKey('score-${g.id}-${white ? 'w' : 'b'}')));
  await tester.pumpAndSettle();
}

String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
String box(Game g, {bool white = true}) =>
    'score ${g.id} ${white ? 'white' : 'black'}';

void main() {
  const one = LogicalKeyboardKey.digit1, zero = LogicalKeyboardKey.digit0;
  Outcome outcome(TournamentController c, Game g) =>
      c.pairingEvent.games.firstWhere((x) => x.id == g.id).outcome;
  List<Game> games(TournamentController c, [int section = 0]) =>
      c.event!.sections[section].rounds.last.games;

  testWidgets('after an entry in Black\'s box the next slip is White\'s', (
    tester,
  ) async {
    final c = await paired(tester);
    final g = games(c);
    await openPairings(tester, c);
    await tapBox(tester, g[0], white: false);
    await press(tester, LogicalKeyboardKey.keyF);
    expect(outcome(c, g[0]), Outcome.whiteForfeit);
    // "0": White lost.
    await press(tester, zero);
    expect(outcome(c, g[1]), Outcome.blackWin);
    // A click on Black's box counts for that one entry too.
    await tapBox(tester, g[2], white: false);
    await press(tester, one);
    expect(outcome(c, g[2]), Outcome.blackWin);
    await press(tester, one);
    expect(outcome(c, g[3]), Outcome.whiteWin);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a player card opened from Black\'s box gives the cursor back to '
      'White\'s column, past a finished board', (tester) async {
    final c = await paired(tester);
    final g = games(c);
    await openPairings(tester, c);
    await tapBox(tester, g[0], white: false);
    await press(tester, LogicalKeyboardKey.space);
    expect(find.byKey(const ValueKey('panel-name')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(focused(), box(g[0]));
    await press(tester, LogicalKeyboardKey.keyD);
    expect(outcome(c, g[0]), Outcome.draw);

    // From the finished board: the draw stands, the slip goes on.
    await tapBox(tester, g[0], white: false);
    await press(tester, LogicalKeyboardKey.space);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, zero);
    expect(outcome(c, g[0]), Outcome.draw);
    expect(outcome(c, g[1]), Outcome.blackWin);

    // The same after any other panel, here Help.
    await tapBox(tester, g[2], white: false);
    await press(tester, LogicalKeyboardKey.f1);
    await press(tester, LogicalKeyboardKey.f1);
    expect(focused(), box(g[2]));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing a correction never leaves the cursor on the board '
      'corrected', (tester) async {
    final c = await paired(tester);
    final g = games(c);
    c.recordResult(g[0].id, Outcome.whiteWin);
    await openPairings(tester, c);
    await tapBox(tester, g[0], white: false);
    await press(tester, LogicalKeyboardKey.f2);
    expect(find.text('Correct board 1'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, zero);
    expect(outcome(c, g[0]), Outcome.whiteWin);
    expect(outcome(c, g[1]), Outcome.blackWin);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (how, undo) in <(String, Future<void> Function(WidgetTester))>[
    ('Ctrl+Z', (t) => chord(t, LogicalKeyboardKey.keyZ)),
    (
      'the Undo button',
      (t) async {
        await t.tap(find.byKey(const ValueKey('undo')));
        await t.pumpAndSettle();
      },
    ),
  ]) {
    testWidgets('$how puts the cursor back on the board undone, and Redo past '
        'it', (tester) async {
      final c = await paired(tester);
      final g = games(c);
      await openPairings(tester, c);
      await tapBox(tester, g[0]);
      await press(tester, one);
      await undo(tester);
      expect(outcome(c, g[0]), Outcome.unreported);
      await press(tester, zero);
      expect(outcome(c, g[0]), Outcome.blackWin);
      expect(outcome(c, g[1]), Outcome.unreported);

      // The key was typed in Black's box, so the right one goes there too.
      await tapBox(tester, g[1], white: false);
      await press(tester, one);
      await undo(tester);
      expect(focused(), box(g[1], white: false));

      // Redo brings the result back; the next slip is the next board's.
      await chord(tester, LogicalKeyboardKey.keyY);
      expect(outcome(c, g[1]), Outcome.blackWin);
      await press(tester, one);
      expect(outcome(c, g[1]), Outcome.blackWin);
      expect(outcome(c, g[2]), Outcome.whiteWin);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the notice\'s Undo puts the cursor back on the board undone', (
    tester,
  ) async {
    final c = await paired(tester);
    final g = games(c);
    await openPairings(tester, c);
    await tapBox(tester, g[0]);
    await press(tester, one);
    await tapBox(tester, g[0]);
    await press(tester, zero);
    expect(focused(), box(g[1]));
    await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
    await tester.pumpAndSettle();
    expect(outcome(c, g[0]), Outcome.whiteWin);
    expect(focused(), box(g[0]));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('undoing a result of a section not on screen leaves no board to '
      'type on', (tester) async {
    final c = await paired(tester, n: 6, sections: 2);
    final open = games(c), reserve = games(c, 1);
    await openPairings(tester, c);
    await tapBox(tester, open[0]);
    await press(tester, one);
    await pickTab(tester, 'reserve');
    await tapBox(tester, reserve[0]);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(outcome(c, open[0]), Outcome.unreported);
    await press(tester, zero);
    expect(reserve.map((g) => outcome(c, g)).toSet(), {Outcome.unreported});
    // The shortcuts still work with the cursor off the boards.
    await chord(tester, LogicalKeyboardKey.keyY);
    expect(outcome(c, open[0]), Outcome.whiteWin);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Enter skips to boards without a result, both ways', (
    tester,
  ) async {
    final c = await paired(tester);
    final g = games(c);
    c.recordResult(g[1].id, Outcome.draw);
    c.recordResult(g[2].id, Outcome.draw);
    await openPairings(tester, c);
    await tapBox(tester, g[0], white: false);
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused(), box(g[3]));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(focused(), box(g[0]));
    // The only board missing keeps the cursor; with none, it rests.
    for (final i in [3, 4]) {
      c.recordResult(g[i].id, Outcome.draw);
    }
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused(), box(g[0]));
    await press(tester, one);
    expect(focused(), 'all results entered');
    await tapBox(tester, g[0]);
    await press(tester, LogicalKeyboardKey.enter);
    final before = c.event!.revision;
    await press(tester, zero);
    expect(c.event!.revision, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Missing only: undo, the filter and a result from elsewhere', (
    tester,
  ) async {
    final c = await paired(tester);
    final g = games(c);
    await openPairings(tester, c);
    await tapBox(tester, g[0]);
    await press(tester, one);
    // The cursor sits on a finished board as the filter takes it away.
    await tapBox(tester, g[0]);
    await tester.tap(find.text('Missing only'));
    await tester.pumpAndSettle();
    await press(tester, zero);
    expect(outcome(c, g[0]), Outcome.whiteWin);
    expect(outcome(c, g[1]), Outcome.blackWin);
    // Its row gone, the undone board comes back with the cursor.
    await chord(tester, LogicalKeyboardKey.keyZ);
    await press(tester, one);
    expect(outcome(c, g[1]), Outcome.whiteWin);
    // The website enters the board under the cursor, and the filter takes it
    // away: a key meant for it must not land on the next one.
    expect(focused(), box(g[2]));
    c.recordResult(g[2].id, Outcome.draw, source: 'example.org');
    await tester.pumpAndSettle();
    await press(tester, one);
    expect(outcome(c, g[2]), Outcome.draw);
    expect(outcome(c, g[3]), Outcome.unreported);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(outcome(c, g[2]), Outcome.unreported);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coming back to a section lands on White\'s box of a board '
      'still missing', (tester) async {
    final c = await paired(tester, n: 6, sections: 2);
    final open = games(c);
    await openPairings(tester, c);
    await tapBox(tester, open[0], white: false);
    await pickTab(tester, 'reserve');
    await pickTab(tester, c.event!.sections.first.id);
    expect(focused(), box(open[0]));
    // Left on a finished board: the next key must not replace it.
    await press(tester, one);
    await tapBox(tester, open[0]);
    await pickTab(tester, 'reserve');
    await pickTab(tester, c.event!.sections.first.id);
    await press(tester, zero);
    expect(outcome(c, open[0]), Outcome.whiteWin);
    expect(outcome(c, open[1]), Outcome.blackWin);
    // A finished round: there is no board to land on.
    await press(tester, one);
    await pickTab(tester, 'reserve');
    await pickTab(tester, c.event!.sections.first.id);
    final before = c.event!.revision;
    await press(tester, zero);
    expect(c.event!.revision, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Tab out of Black\'s box and back returns to White\'s', (
    tester,
  ) async {
    final c = await paired(tester);
    final g = games(c);
    await openPairings(tester, c);
    await tapBox(tester, g[1], white: false);
    await press(tester, LogicalKeyboardKey.tab);
    expect(focused(), isNot(startsWith('score ')));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(focused(), box(g[1]));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the crosstable: undo goes back to the cell, the last result '
      'leaves none, and it never takes the cursor from the boards', (
    tester,
  ) async {
    final c = await paired(tester, n: 4);
    final g = games(c);
    await openPairings(tester, c);
    Future<void> tapCell(Game g, String player) async {
      final cell = find.byKey(ValueKey('standing-score-${g.id}-$player'));
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      await tester.tap(cell);
      await tester.pumpAndSettle();
    }

    await tapCell(g[0], g[0].black);
    await press(tester, one);
    expect(outcome(c, g[0]), Outcome.blackWin);
    await chord(tester, LogicalKeyboardKey.keyZ);
    await press(tester, zero);
    expect(outcome(c, g[0]), Outcome.whiteWin);
    await press(tester, LogicalKeyboardKey.keyD);
    expect(outcome(c, g[1]), Outcome.draw);
    // One key too many.
    final before = c.event!.revision;
    await press(tester, one);
    expect(c.event!.revision, before);
    // Back on the page, a cell used earlier does not take the cursor.
    await chord(tester, LogicalKeyboardKey.keyZ);
    await tapCell(g[1], g[1].black);
    await tester.tap(find.text('Players').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    expect(focused(), box(g[1]));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Esc after looking a board up shows every board again, with the '
      'cursor on the first still to enter', (tester) async {
    final c = await paired(tester);
    await openPairings(tester, c);
    final games = c.event!.sections.single.rounds.single.games;
    final search = find.byKey(const ValueKey('board-search'));
    for (final entered in [false, true]) {
      await tester.tap(search);
      await tester.pumpAndSettle();
      await tester.enterText(search, '3');
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('score-${games[0].id}-w')), findsNothing);
      if (entered) {
        // The board looked up is scored first; Esc then works from there.
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.digit1);
        expect(
          c.event!.games.where((g) => g.outcome == Outcome.whiteWin),
          hasLength(1),
        );
      }
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(ValueKey('score-${games[0].id}-w')), findsOneWidget);
      expect(focused(), box(games[0]));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a no-show in the first game of a match leads to the same '
      'player in the second', (tester) async {
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('Blitz');
    addTearDown(c.dispose);
    c.importPlayers([
      for (var i = 0; i < 4; i++)
        Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 50),
    ]);
    c.addSection('Blitz', Format.swiss, 2);
    c.change(
      'Two games a round',
      c.event!.copy(
        sections: [c.event!.sections.single.copy(doubleGames: true)],
      ),
    );
    c.post((await tester.runAsync(() => c.propose()))!);
    await openPairings(tester, c);
    List<Game> games() => c.event!.sections.single.rounds.single.games;
    final first = games().first;
    final absent = first.white;
    await tapBox(tester, first);
    await press(tester, LogicalKeyboardKey.keyF);
    await press(tester, LogicalKeyboardKey.keyF);
    final match = [
      for (final g in games())
        if ({g.white, g.black}.contains(absent)) g,
    ];
    expect(match, hasLength(2));
    for (final g in match) {
      expect(
        g.outcome,
        g.white == absent ? Outcome.blackForfeit : Outcome.whiteForfeit,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('All rounds brings the board with the cursor into view', (
    tester,
  ) async {
    final c = await paired(tester, n: 30);
    for (var round = 1; round <= 2; round++) {
      for (final g in c.event!.sections.single.rounds.last.games) {
        c.recordResult(g.id, Outcome.draw);
      }
      c.post((await tester.runAsync(() => c.propose()))!);
    }
    await openPairings(tester, c);
    await tester.tap(find.byKey(const ValueKey('all-rounds')));
    await tester.pumpAndSettle();
    final first = c.event!.sections.single.rounds.last.games.first;
    expect(focused(), box(first));
    expect(
      find.byKey(ValueKey('score-${first.id}-w')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
