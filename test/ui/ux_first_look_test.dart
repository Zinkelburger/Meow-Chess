// What a director notices in the first minutes: the app's own font on every
// button, tabs and forms that stand still, and the next boards in sight.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/main.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/player_panel.dart';
import 'package:meow_chess/ui/theme.dart';

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

TournamentController swiss(
  int players, {
  List<String> sections = const ['Open'],
}) {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create('Club Open');
  c.importPlayers([
    for (var i = 0; i < players; i++)
      Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 5),
  ]);
  for (final name in sections) {
    c.addSection(name, Format.swiss, 4);
  }
  return c;
}

Finder keyed(String key) => find.byKey(ValueKey(key));

/// The field the cursor is in, by its label.
String? cursorIn(WidgetTester tester) => FocusManager
    .instance
    .primaryFocus
    ?.context
    ?.findAncestorWidgetOfExactType<TextField>()
    ?.decoration
    ?.labelText;

void main() {
  test('text styles add no letter spacing and buttons keep the app font', () {
    for (final brightness in Brightness.values) {
      final text = meowTheme(brightness).textTheme;
      for (final style in [
        text.bodyLarge, text.bodyMedium, text.bodySmall, //
        text.titleMedium, text.labelLarge, text.labelMedium, text.labelSmall,
      ]) {
        expect(style!.letterSpacing, 0);
      }
    }
    expect(buttonTextOf(12).fontFamily, 'Inter');
  });

  test('no button in the app sets a text style without its font', () {
    for (final file in Directory('lib/ui').listSync().whereType<File>()) {
      expect(
        file.readAsStringSync(),
        isNot(matches(RegExp(r'\btextStyle: const TextStyle\((?!fontFamily)'))),
        reason: '${file.path}: use buttonTextOf, which keeps Inter',
      );
    }
  });

  testWidgets('choosing a section tab moves no tab', (tester) async {
    final c = swiss(12, sections: ['A', 'B', 'C']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    // The strip scrolls to the chosen tab, so places are taken from its
    // first section: a tab that changes width moves those after it.
    List<double> tabs() {
      final start = tester
          .getTopLeft(keyed('section-chip-${c.event!.sections.first.id}'))
          .dx;
      return [
        for (final s in c.event!.sections)
          tester.getTopLeft(keyed('section-chip-${s.id}')).dx - start,
      ];
    }

    final before = tabs();
    for (final s in c.event!.sections) {
      await tester.tap(keyed('section-chip-${s.id}'));
      await tester.pumpAndSettle();
      expect(tabs(), before, reason: s.name);
    }
  });

  testWidgets('typing results keeps the next boards in sight', (tester) async {
    await tester.runAsync(loadInter);
    final c = swiss(120);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final games = [...c.event!.games]
      ..sort((a, b) => a.board.compareTo(b.board));
    await tester.tap(keyed('score-${games.first.id}-w'));
    await tester.pumpAndSettle();
    // The boards show down to the keys under them.
    final foot = tester.getRect(keyed('result-legend')).top;
    expect(foot, lessThan(768));
    // A click never slides the page from under the mouse, wherever it is.
    for (final g in games.take(18)) {
      final box = keyed('score-${g.id}-w');
      if (box.evaluate().isEmpty) break;
      final at = tester.getRect(box);
      if (at.bottom > foot) break;
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(tester.getRect(box), at, reason: 'board ${g.board}');
    }
    await tester.tap(keyed('score-${games.first.id}-w'));
    await tester.pumpAndSettle();
    var jumps = 0;
    for (var i = 0; i < 40; i++) {
      final next = keyed('score-${games[i + 1].id}-w');
      final was = tester.getTopLeft(next).dy;
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(keyed('score-${games[i + 3].id}-w')).dy,
        lessThan(foot - 33),
        reason: 'board ${i + 4} while board ${i + 2} is entered',
      );
      if ((tester.getTopLeft(next).dy - was).abs() > .5) jumps++;
    }
    // Three boards stay in sight before the cursor and three after it; each
    // jump carries the page the rest of the way.
    final inSight =
        (foot - tester.getRect(keyed('board-column-header')).bottom) ~/ 33;
    expect(inSight, greaterThan(9));
    expect(
      jumps,
      lessThanOrEqualTo((40 / (inSight - 6)).ceil()),
      reason: 'a jump now and then, not a nudge',
    );
  });

  testWidgets('a no-show leaves every board where it was', (tester) async {
    final c = swiss(8);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final games = [...c.event!.games]
      ..sort((a, b) => a.board.compareTo(b.board));
    List<Rect> boxes() => [
      for (final g in games) tester.getRect(keyed('score-${g.id}-w')),
    ];
    final before = boxes();
    c.recordResult(games.first.id, Outcome.whiteForfeit);
    await tester.pumpAndSettle();
    expect(
      keyed('withdraw-${games.first.id}-${games.first.black}'),
      findsOneWidget,
    );
    expect(boxes(), before);
  });

  testWidgets('New section opens at its top, and quads move nothing', (
    tester,
  ) async {
    final c = swiss(12, sections: []);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(keyed('new-section'));
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Section name');
    final format = tester.getRect(keyed('new-section-format'));
    final panel = tester.getRect(keyed('new-section-panel'));
    expect(format.top, greaterThan(panel.top));
    final pool = tester.getRect(keyed('pool-unassigned'));
    final create = tester.getRect(keyed('create-section')).top;
    await tester.tap(find.text('Quads'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(keyed('new-section-name')).enabled, false);
    expect(tester.getRect(keyed('new-section-format')), format);
    expect(tester.getRect(keyed('create-section')).top, create);
    expect(tester.getRect(keyed('pool-unassigned')).left, pool.left);
  });

  testWidgets('a refused player keeps the cursor, and the next Enter adds', (
    tester,
  ) async {
    final c = swiss(4);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Add player'));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Full name');
    tester.testTextInput.enterText('Late Entry');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(c.event!.players.last.name, 'Late Entry');
    expect(cursorIn(tester), 'Full name');
  });

  testWidgets('after Esc closes a card, ticking a player offers actions', (
    tester,
  ) async {
    final c = swiss(4);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Player 1'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPanel), findsOneWidget);
    // The dock's own way of closing, as Esc outside the card is.
    Dock.maybeOf(tester.element(find.byType(PlayerPanel)))!.close();
    await tester.pumpAndSettle();
    expect(find.byType(PlayerPanel), findsNothing);
    final row = find.byKey(const ValueKey(('player-row', 'p2')));
    await tester.tap(
      find.descendant(of: row, matching: find.byType(PlainCheckbox)),
    );
    await tester.pumpAndSettle();
    expect(keyed('selection-panel'), findsOneWidget);
  });

  testWidgets('Review import stays in sight under a long pasted list', (
    tester,
  ) async {
    final c = swiss(4);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(keyed('player-tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    final review = find.widgetWithText(FilledButton, 'Review import');
    final before = tester.getRect(review);
    await tester.enterText(
      keyed('paste-roster'),
      ['Name,Rating', for (var i = 0; i < 90; i++) 'Entry $i,1500'].join('\n'),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(review), before);
    expect(before.bottom, lessThan(768));
    expect(review.hitTestable(), findsOneWidget);
  });

  testWidgets('a typed result redraws the rows it changes, not the page', (
    tester,
  ) async {
    final c = swiss(60);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    // Too narrow for both side by side: boards and crosstable on one page,
    // all of it laid out.
    await mountWorkspace(tester, c, size: const Size(1280, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final games = [...c.event!.games]
      ..sort((a, b) => a.board.compareTo(b.board));
    await tester.tap(keyed('score-${games.first.id}-w'));
    await tester.pumpAndSettle();
    var widgets = 0;
    final boards = <String>{};
    debugOnRebuildDirtyWidget = (e, _) {
      widgets++;
      if (e.widget.key case ValueKey<String>(
        :final value,
      ) when value.startsWith('game-')) {
        boards.add(value);
      }
    };
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    expect(c.event!.games.where((g) => g.outcome.resolved), hasLength(1));
    // 23,858 when every board and player was redrawn; 3,680 when written.
    expect(widgets, lessThan(6000));
    // The board entered and the one the cursor moved to.
    expect(boards, {'game-${games[0].id}', 'game-${games[1].id}'});
  });

  testWidgets('a kept row acts on the event as it is now', (tester) async {
    final c = swiss(8);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final games = [...c.event!.games]
      ..sort((a, b) => a.board.compareTo(b.board));
    // Everything around board 4 changes while its own row stays as drawn.
    for (final g in games.take(3)) {
      c.recordResult(g.id, Outcome.draw);
    }
    await tester.pumpAndSettle();
    await tester.tap(keyed('score-${games[3].id}-b'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(c.event!.games.map((g) => g.outcome).toSet(), {
      Outcome.draw,
      Outcome.blackWin,
    });
    expect(keyed('all-results-entered'), findsOneWidget);
    // A name, a withdrawal and Undo reach the rows that show them.
    final white = c.event!.player(games[1].white);
    c.savePlayer(white.copy(name: 'Renamed Player'));
    await tester.pumpAndSettle();
    expect(find.text('Renamed Player'), findsNWidgets(2));
    c.undo();
    await tester.pumpAndSettle();
    expect(find.text('Renamed Player'), findsNothing);
    expect(find.text(white.name), findsNWidgets(2));
    c.undo();
    await tester.pumpAndSettle();
    expect(keyed('all-results-entered'), findsNothing);
    expect(
      find.descendant(
        of: keyed('score-${games[3].id}-b'),
        matching: find.text('1'),
      ),
      findsNothing,
    );
  });

  testWidgets('the cursor is in the box that opens with a reason to type', (
    tester,
  ) async {
    final c = swiss(8);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await tester.tap(keyed('score-${c.event!.games.first.id}-w'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Reason');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    c.recordResult(c.event!.games.first.id, Outcome.draw);
    await tester.pumpAndSettle();
    await tester.tap(keyed('change-pairings'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('repair-unstarted'));
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Reason');
  });

  testWidgets('Enter in Help and Find player keeps the cursor', (tester) async {
    final c = swiss(8);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(keyed('help'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('quad');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Search help');
    expect(find.text('All articles'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('Player 3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(cursorIn(tester), 'Name, US Chess ID or #number');
  });

  testWidgets('recent events are listed by name, not by file', (tester) async {
    final directory = Directory.systemTemp.createTempSync('meow-names-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/some-file.meow';
    fixture(count: 4, path: path).dispose();
    final name = SqliteEventRepository.summary(path)!.name;
    final read = RecentEvent.read(path);
    expect(read.title, name);
    expect(RecentEvent.read(path, read), same(read));
    final damaged = File('${directory.path}/club-night.meow')
      ..writeAsStringSync('not a database');
    expect(RecentEvent.read(damaged.path).title, 'club-night');
    expect(RecentEvent.read('${directory.path}/gone.meow').title, 'gone');
  });
}
