// The boards and the crosstable keep the rows a change does not touch. After
// every one of many changes the page must read as if it were drawn afresh.
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

import 'workspace_host.dart';

/// Every word on the page and how it is drawn, in order.
List<String> page(WidgetTester tester) => [
  for (final e in find.byType(RichText).evaluate())
    if (e.widget case final RichText w)
      '${w.text.toPlainText()} ${w.text.style?.decoration} '
          '${w.text.style?.color}',
];

void main() {
  for (final (size, seed) in [
    (const Size(1366, 768), 1),
    (const Size(1366, 768), 2),
    (const Size(1920, 1080), 3),
  ]) {
    testWidgets('kept rows never go stale, ${size.width.toInt()} wide, '
        'seed $seed', (tester) async {
      final random = Random(seed);
      final c = TournamentController(SqliteEventRepository(':memory:'))
        ..create('Club Open');
      addTearDown(c.dispose);
      c.importPlayers([
        for (var i = 0; i < 13; i++)
          Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 40),
      ]);
      c.addSection('Open', Format.swiss, 4);
      c.post((await tester.runAsync(() => c.propose()))!);
      await mountWorkspace(tester, c, size: size);
      await tester.tap(find.text('Pairings').first);
      await tester.pumpAndSettle();
      final outcomes = [
        Outcome.whiteWin,
        Outcome.blackWin,
        Outcome.draw,
        Outcome.whiteForfeit,
        Outcome.doubleForfeit,
        Outcome.unfinished,
      ];
      final did = <String>[];
      for (var step = 0; step < 40; step++) {
        final e = c.event!, section = e.sections.single;
        final player = e.players[random.nextInt(e.players.length)];
        final games = section.rounds.last.games;
        final game = games[random.nextInt(games.length)];
        try {
          switch (random.nextInt(10)) {
            case 0:
              did.add('rename ${player.id}');
              c.savePlayer(player.copy(name: '${player.name}*'));
            case 1:
              did.add('withdraw ${player.id} ${!player.withdrawn}');
              c.setWithdrawn([player.id], !player.withdrawn);
            case 2 when c.canUndo:
              did.add('undo');
              c.undo();
            case 3 when c.canRedo:
              did.add('redo');
              c.redo();
            case 4 when section.rounds.last.complete:
              did.add('pair');
              c.post((await tester.runAsync(() => c.propose()))!);
            case 5:
              did.add('team ${player.id}');
              c.savePlayer(player.copy(team: 'Team $step'));
            default:
              final to = outcomes[random.nextInt(outcomes.length)];
              did.add('board ${game.board} ${to.name}');
              c.recordResult(game.id, to);
          }
        } on TournamentException {
          did.add('refused');
        }
        await tester.pumpAndSettle();
        final kept = page(tester);
        // A hot reload forgets every kept row.
        tester.binding.buildOwner!.reassemble(tester.binding.rootElement!);
        await tester.pumpAndSettle();
        expect(kept, page(tester), reason: did.join(', '));
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
