import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';
import 'package:meow_chess/domain/round_facts.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

/// Entries as a registration list gives them, in no order of rating.
TournamentController signedUp(
  List<int> ratings, {
  Format format = Format.swiss,
}) {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create('Club Swiss');
  addTearDown(c.dispose);
  c.importPlayers([
    for (final (i, r) in ratings.indexed)
      Player(id: 'p$i', name: 'Player $i', rating: r),
  ]);
  c.addSection('Open', format, 3);
  return c;
}

List<String> numbered(TournamentController c) =>
    pairingNumbers(c.event!, c.event!.sections.single).keys.toList();

void main() {
  test(
    'a Swiss is numbered by rating until round 1 fixes the numbers',
    () async {
      final c = signedUp([1500, 0, 2100, 1500, 1300, 1900]);
      // Equal ratings keep their order on the list; the unrated go last.
      final order = ['p2', 'p5', 'p0', 'p3', 'p4', 'p1'];
      expect(numbered(c), order);
      // Someone entering before round 1 takes a place by rating.
      c.importPlayers([Player(id: 'q', name: 'Quinn', rating: 2000)]);
      c.movePlayers(['q'], c.event!.sections.single.id);
      final all = ['p2', 'q', 'p5', 'p0', 'p3', 'p4', 'p1'];
      expect(numbered(c), all);

      c.post(await c.propose());
      expect(numbered(c), all);
      expect(c.event!.sections.single.players, all);

      // A corrected rating renumbers nobody now, and a late entry goes last.
      final e = c.event!;
      c.change(
        'Correct a rating',
        e.copy(
          players: [
            for (final p in e.players) p.id == 'p4' ? p.copy(rating: 2400) : p,
          ],
        ),
      );
      expect(numbered(c), all);
      c.importPlayers([Player(id: 'late', name: 'Late', rating: 2300)]);
      c.movePlayers(['late'], c.event!.sections.single.id);
      expect(numbered(c), [...all, 'late']);

      // A section numbered some other way before this rule keeps its numbers.
      final s = c.event!.sections.single;
      final older = c.event!.copy(
        sections: [s.copy(players: s.players.reversed.toList())],
      );
      expect(
        pairingNumbers(older, older.sections.single).keys,
        s.players.reversed,
      );
    },
  );

  test('numbering by rating pairs the section no differently', () {
    final random = Random(7);
    for (var trial = 0; trial < 20; trial++) {
      final n = 5 + random.nextInt(12);
      final players = [
        for (var i = 0; i < n; i++)
          Player(
            id: 'p$i',
            name: 'Player $i',
            // Few ratings, so many are equal, and some unrated.
            rating: random.nextInt(5) * 400,
          ),
      ];
      final listed = Section(
        id: 's',
        name: 'Open',
        players: [for (final p in players) p.id],
      );
      final e = Event(
        id: 'e',
        name: 'Swiss',
        date: '2026-10-03',
        players: players,
        sections: [listed],
      );
      final sorted = listed.copy(players: ratingNumbering(e, listed));
      List<Object> pairs(Section s) {
        var id = 0;
        final r = proposeRound(e.copy(sections: [s]), s, () => 'g${id++}');
        return [
          for (final g in r.games) (g.board, g.white, g.black),
          for (final b in r.byes) (b.player, b.points),
        ];
      }

      expect(pairs(sorted), pairs(listed), reason: 'trial $trial');
    }
  });

  test('a schedule\'s own numbers stay in list order', () {
    for (final format in [Format.roundRobin, Format.ladder, Format.bughouse]) {
      final c = signedUp([1500, 1900, 1700, 2100], format: format);
      expect(numbered(c), ['p0', 'p1', 'p2', 'p3'], reason: format.name);
    }
    final quad = signedUp([1500, 1900, 1700, 2100], format: Format.quad);
    expect(numbered(quad), ['p0', 'p1', 'p2', 'p3']);
  });
}
