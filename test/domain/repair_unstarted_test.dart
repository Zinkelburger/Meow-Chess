// Pairing again the boards of a round that have not started: whatever is
// kept stays as it is, everyone else is seated once, players who meet as
// they did keep their colors, and late entries get a game.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';

String Function() ids(String prefix) {
  var next = 0;
  return () => '$prefix${next++}';
}

/// A Swiss of [ratings], p0 first, on boards from 1.
Event field(List<int> ratings, {ColorToss toss = ColorToss.higherWhite}) =>
    Event(
      id: 'e',
      name: 'Re-pairing',
      date: '2026-10-09',
      colorToss: toss,
      players: [
        for (final (i, r) in ratings.indexed)
          Player(id: 'p$i', name: 'Player $i', rating: r),
      ],
      sections: [
        Section(
          id: 's',
          name: 'Open',
          players: [for (var i = 0; i < ratings.length; i++) 'p$i'],
          plannedRounds: 5,
        ),
      ],
    );

Event withLast(Event e, Round round, {bool posting = false}) {
  final s = e.sections.single;
  return e.copy(
    sections: [
      s.copy(
        rounds: [
          ...posting ? s.rounds : s.rounds.take(s.rounds.length - 1),
          round,
        ],
      ),
    ],
  );
}

Event post(Event e, String Function() id) =>
    withLast(e, proposeRound(e, e.sections.single, id), posting: true);

/// [e] with another player who came once the latest round was up.
Event enter(Event e, String id, int rating, {String reason = lateEntryBye}) {
  final s = e.sections.single, n = s.rounds.length;
  return e.copy(
    players: [
      ...e.players,
      Player(
        id: id,
        name: 'Late $id',
        rating: rating,
        byes: {for (var r = 1; r <= n; r++) r: 1},
      ),
    ],
    sections: [
      s.copy(
        players: [...s.players, id],
        rounds: [
          for (final r in s.rounds)
            r.copy(byes: [...r.byes, ByeAward(id, 1, reason)]),
        ],
      ),
    ],
  );
}

Round last(Event e) => e.sections.single.rounds.last;

Round repair(
  Event e,
  Iterable<String> keep, {
  Set<String> late = const {},
  String Function()? id,
}) => repairUnstartedRound(
  e,
  e.sections.single,
  keep.toSet(),
  id ?? ids('n'),
  late: late,
);

void main() {
  test('random re-pairings keep what is kept, seat everyone once and turn '
      'no pair round', () {
    var unchanged = 0, seatedLate = 0, checked = 0;
    for (var seed = 0; seed < 400; seed++) {
      final rng = Random(seed), id = ids('g$seed-');
      final n = 4 + rng.nextInt(30);
      final ratings = ([
        for (var r = 1001; r < 2400; r += 2) r,
      ]..shuffle(rng)).take(n).toList();
      final toss = rng.nextBool()
          ? ColorToss.higherWhite
          : ColorToss.higherBlack;
      var e = post(field(ratings, toss: toss), id);
      final rounds = 1 + rng.nextInt(3);
      for (var r = 1; r < rounds; r++) {
        e = withLast(
          e,
          last(e).copy(
            games: [
              for (final g in last(e).games)
                g.copy(
                  outcome: const [
                    Outcome.whiteWin,
                    Outcome.blackWin,
                    Outcome.draw,
                  ][rng.nextInt(3)],
                ),
            ],
          ),
        );
        e = post(e, id);
      }
      final kept = [
        for (final g in last(e).games)
          if (rng.nextBool()) g,
      ];
      // Some of the kept have been played, and some of the rest have left.
      e = withLast(
        e,
        last(e).copy(
          games: [
            for (final g in last(e).games)
              kept.contains(g) && rng.nextBool()
                  ? g.copy(outcome: Outcome.draw)
                  : g,
          ],
        ),
      );
      final seatedInKept = {
        for (final g in kept) ...[g.white, g.black],
      };
      e = e.copy(
        players: [
          for (final p in e.players)
            !seatedInKept.contains(p.id) && rng.nextInt(12) == 0
                ? p.copy(withdrawn: true)
                : p,
        ],
      );
      final late = <String>{};
      for (var i = rng.nextInt(4); i > 0; i--) {
        e = enter(e, 'late$i', 1000 + 2 * (i + 3 * rng.nextInt(200)));
        if (rng.nextInt(4) > 0) late.add('late$i');
      }
      final old = last(e);
      final Round now;
      try {
        now = repair(e, kept.map((g) => g.id), late: late, id: id);
      } on TournamentException {
        continue; // Nobody to pair, or no one left who may have the bye.
      }
      checked++;
      final why = 'seed $seed';
      // No kept board changes.
      for (final g in kept) {
        expect(
          jsonEncode(now.games.firstWhere((x) => x.id == g.id).toJson()),
          jsonEncode(old.games.firstWhere((x) => x.id == g.id).toJson()),
          reason: why,
        );
      }
      // Nobody is lost, or in two places.
      expect(
        [
          for (final g in now.games) ...[g.white, g.black],
          for (final b in now.byes) b.player,
        ]..sort(),
        [...e.sections.single.players]..sort(),
        reason: why,
      );
      final boards = [for (final g in now.games) g.board];
      expect(boards.toSet(), hasLength(boards.length), reason: why);
      // A late entry not ticked, or left over, has the bye they had.
      for (final b in old.byes.where(isLateEntry)) {
        final after = now.byes.where((x) => x.player == b.player).firstOrNull;
        if (after == null) {
          expect(late, contains(b.player), reason: why);
          seatedLate++;
        } else {
          expect(after.toJson(), b.toJson(), reason: why);
        }
      }
      final colors = {for (final g in old.games) '${g.white}/${g.black}'};
      for (final g in now.games) {
        if (kept.any((k) => k.id == g.id)) continue;
        expect(
          colors,
          isNot(contains('${g.black}/${g.white}')),
          reason: '$why: board ${g.board} turned round',
        );
        if (colors.contains('${g.white}/${g.black}')) {
          unchanged++;
        } else if (now.number == 1) {
          // The alternation the round was posted with, down the boards.
          final higherWhite =
              e.player(g.white).rating > e.player(g.black).rating;
          expect(
            higherWhite,
            (toss == ColorToss.higherWhite) == g.board.isOdd,
            reason: '$why: new pair on board ${g.board}',
          );
        }
      }
    }
    expect(checked, greaterThan(300));
    expect(unchanged, greaterThan(100));
    expect(seatedLate, greaterThan(100));
  });

  test('the first board kept leaves every other pair and color alone', () {
    final e = post(
      field([for (var i = 0; i < 8; i++) 2000 - i * 50]),
      ids('g'),
    );
    String seats(Round r) =>
        [for (final g in r.games) '${g.board} ${g.white}-${g.black}'].join(' ');
    expect(seats(repair(e, [last(e).games.first.id])), seats(last(e)));
  });

  group('a late entry', () {
    /// Seven players, so one of them has the round's bye.
    final odd = post(
      field([for (var i = 0; i < 7; i++) 2000 - i * 50]),
      ids('g'),
    );
    final all = [for (final g in last(odd).games) g.id];
    final byePlayer = last(odd).byes.single.player;

    test('plays whoever has the bye, with every board kept', () {
      final e = enter(odd, 'late', 1500);
      final r = repair(e, all, late: {'late'});
      expect(r.games.take(3).map((g) => g.id), all);
      expect({r.games.last.white, r.games.last.black}, {'late', byePlayer});
      expect(r.games.last.board, 4);
      expect(r.byes, isEmpty);
    });

    test('plays another late entry, and a third keeps the bye they had', () {
      final even = post(field([1900, 1800, 1700, 1600]), ids('g'));
      final kept = [for (final g in last(even).games) g.id];
      var e = enter(enter(even, 'l1', 1500), 'l2', 1400);
      expect(repair(e, kept, late: {'l1', 'l2'}).games, hasLength(3));
      e = enter(e, 'l3', 1300);
      final r = repair(e, kept, late: {'l1', 'l2', 'l3'});
      expect(r.games, hasLength(3));
      expect(r.byes.single.points, 1);
      expect(r.byes.single.reason, lateEntryBye);
      expect(r.explanations.join(' '), isNot(contains('Full-point bye')));
    });

    test('alone, or not a late entry, is refused in words', () {
      final even = post(field([1900, 1800, 1700, 1600]), ids('g'));
      final kept = [for (final g in last(even).games) g.id];
      Matcher refuses(String text) => throwsA(
        isA<TournamentException>().having(
          (x) => x.message,
          'message',
          contains(text),
        ),
      );
      expect(
        () => repair(enter(even, 'l1', 1500), kept, late: {'l1'}),
        refuses('Nobody is free to play Late l1'),
      );
      expect(
        () => repair(even, kept, late: {'p0'}),
        refuses('is not sitting out round 1 as a late entry'),
      );
    });
  });
}
