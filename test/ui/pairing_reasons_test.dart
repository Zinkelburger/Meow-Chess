// The card and Help answer "why am I paired this way?".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/help_panel.dart';
import 'package:meow_chess/ui/pairing_reasons.dart';
import 'package:meow_chess/ui/player_panel.dart';

import '../application/late_entry_test.dart' show finish, open, swiss;
import '../support.dart';
import 'late_entry_panel_test.dart' show show;

void main() {
  testWidgets('the card shows what the pairing knew about the player', (
    tester,
  ) async {
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() async => c.post(await c.propose()));
    finish(c);
    await tester.runAsync(() async => c.post(await c.propose()));
    final s = open(c), round = s.rounds.last;
    final game = round.games.first;
    final why = pairingReasons(c.event!, s, game.black)!;
    expect(why.round, 2);
    expect(why.summary, contains(c.event!.player(game.white).name));
    expect(why.summary, startsWith('Black'));
    final was = s.rounds.first.games.firstWhere(
      (g) => g.white == game.black || g.black == game.black,
    );
    expect(
      why.facts.first.$2,
      endsWith('colors ${was.white == game.black ? 'W' : 'B'}'),
    );
    expect(why.reasons, isNotEmpty);
    // What the pairing recorded about a player is on that player's card.
    for (final p in c.event!.players) {
      for (final line in round.explanations.where((l) => l.contains(p.name))) {
        if (line.length > 400) continue;
        expect(pairingReasons(c.event!, s, p.id)!.reasons, contains(line));
      }
    }
    await show(
      tester,
      PlayerPanel(
        controller: c,
        player: c.event!.player(game.black),
        onClose: () {},
      ),
    );
    await openPanelGroup(tester, 'pairing');
    expect(find.text(why.reasons.first), findsOneWidget);
  });

  test('a name inside a longer one is not that player', () {
    final e = Event(
      id: 'e',
      name: 'E',
      date: '2026-01-10',
      players: [
        Player(id: 'a', name: 'Ann Lee', rating: 1500),
        Player(id: 'b', name: 'Ann Leeson', rating: 1400),
        Player(id: 'c', name: 'Bo', rating: 1300),
        Player(id: 'd', name: 'Cy', rating: 1200),
      ],
      sections: [
        Section(
          id: 's',
          name: 'Open',
          format: Format.swiss,
          players: const ['a', 'b', 'c', 'd'],
          rounds: [
            Round(
              number: 1,
              games: [
                Game(id: 'g1', board: 1, white: 'a', black: 'c'),
                Game(id: 'g2', board: 2, white: 'b', black: 'd'),
              ],
              explanations: const ['Ann Leeson drops.', 'Ann Lee drops.'],
            ),
          ],
        ),
      ],
    );
    final s = e.sections.single;
    expect(pairingReasons(e, s, 'a')!.reasons, ['Ann Lee drops.']);
    expect(pairingReasons(e, s, 'd')!.reasons, ['Ann Leeson drops.']);
  });

  test('Help answers the questions directors searched for', () {
    for (final (query, id) in [
      ('playing down', 'why'),
      ('black', 'why'),
      ('color', 'why'),
      ('upload', 'upload'),
      ('MUIR', 'upload'),
    ]) {
      expect(
        [
          for (final a in helpArticles)
            if (a.matches(query)) a.id,
        ],
        contains(id),
        reason: query,
      );
    }
  });

  testWidgets('Help opens the issues page, or says to copy its address', (
    tester,
  ) async {
    final c = fixture();
    addTearDown(c.dispose);
    final opened = <Uri>[];
    await show(
      tester,
      HelpPanel(
        controller: c,
        onClose: () {},
        open: (uri) async {
          opened.add(uri);
          return false;
        },
      ),
    );
    final report = find.byKey(const ValueKey('help-issues'));
    await tester.ensureVisible(report);
    await tester.tap(report);
    await tester.pumpAndSettle();
    expect(opened.single.toString(), issuesPage);
    expect(find.textContaining('No browser opened'), findsOneWidget);
    expect(find.textContaining(issuesPage), findsOneWidget);
  });
}
