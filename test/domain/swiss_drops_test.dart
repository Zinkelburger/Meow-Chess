import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';
import 'package:meow_chess/domain/standings.dart';

/// Rule 29D: players are paired as close to their score groups as possible.
///
/// The worked cases are ones the engine once got wrong. The random events
/// compare every proposal with all the pairings the field allows, using
/// nothing from the engine but its answer.
String Function() ids(String prefix) {
  var next = 0;
  return () => '$prefix${next++}';
}

/// An event whose earlier rounds were played as given: `A-B=1` is a white
/// win, `=.5` a draw and `=0` a black win. [byes] are (points, allocated).
Event played(
  Map<String, int> ratings,
  int planned,
  List<(String, Map<String, (int, bool)>)> rounds,
) => Event(
  id: 'drops',
  name: 'Drops',
  date: '2026-12-21',
  colorToss: ColorToss.higherWhite,
  players: [
    for (final MapEntry(:key, :value) in ratings.entries)
      Player(id: key, name: key, rating: value, memberId: '1000000$value'),
  ],
  sections: [
    Section(
      id: 's',
      name: 'Open',
      players: ratings.keys.toList(),
      plannedRounds: planned,
      rounds: [
        for (final (i, (games, byes)) in rounds.indexed)
          Round(
            number: i + 1,
            games: [
              for (final (b, text) in games.split(' ').indexed)
                Game(
                  id: 'r${i + 1}b$b',
                  white: text[0],
                  black: text[2],
                  board: b + 1,
                  outcome: switch (text.substring(4)) {
                    '1' => Outcome.whiteWin,
                    '0' => Outcome.blackWin,
                    _ => Outcome.draw,
                  },
                ),
            ],
            byes: [
              for (final MapEntry(:key, :value) in byes.entries)
                ByeAward(key, value.$1, 'Bye', allocated: value.$2),
            ],
          ),
      ],
    ),
  ],
);

Set<String> pairsOf(Round r) => {
  for (final g in r.games) ([g.white, g.black]..sort()).join('-'),
};

/// Every way to pair [left] under [ok].
Iterable<List<(String, String)>> everyPairing(
  List<String> left,
  bool Function(String, String) ok,
) sync* {
  if (left.isEmpty) {
    yield const [];
    return;
  }
  final a = left.first;
  for (final b in left.skip(1)) {
    if (!ok(a, b)) continue;
    final rest = [
      for (final c in left)
        if (c != a && c != b) c,
    ];
    for (final more in everyPairing(rest, ok)) {
      yield [(a, b), ...more];
    }
  }
}

/// How far a pairing strays from the score groups, most serious first: the
/// players who cross the line under each group, from the top group down,
/// then how far any of them jump.
List<int> strays(List<(String, String)> games, Map<String, int> scores) {
  final levels = {
    for (final (a, b) in games) ...[scores[a]!, scores[b]!],
  }.toList()..sort((a, b) => b.compareTo(a));
  final group = {for (final (i, s) in levels.indexed) s: i};
  final lines = List.filled(levels.length, 0);
  var jumps = 0;
  for (final (a, b) in games) {
    final x = group[scores[a]]!, y = group[scores[b]]!;
    for (var line = min(x, y); line < max(x, y); line++) {
      lines[line]++;
    }
    final far = (x - y).abs() - 1;
    if (far > 0) jumps += far * far;
  }
  return [...lines, jumps];
}

int compare(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}

void main() {
  test('29D1b: the odd player\'s opponent does not strand the others', () {
    // A has 1 point, B, C and D have half a point, E and F none; C and D
    // have met. A against B, the highest-rated, would send both C and D
    // down. A against D keeps B and C together.
    final e = played(
      {'A': 2000, 'B': 1900, 'C': 1800, 'D': 1700, 'E': 1600, 'F': 1500},
      4,
      [
        ('A-E=1 C-D=.5', {'B': (1, false), 'F': (0, false)}),
      ],
    );
    final r = proposeRound(e, e.sections.single, ids('x'));
    printOnFailure(r.explanations.join('\n'));
    expect(pairsOf(r), contains('E-F'));
    expect(pairsOf(r), anyOf(contains('B-C'), contains('B-D')));
  });

  test('29D2 example 2: two odd players both find opponents in the group '
      'below', () {
    // B and C lead with 2½ and have met. D and F have 2, and B has met F.
    // B takes D only if C can take F.
    final e = played(
      {'A': 1000, 'B': 950, 'C': 900, 'D': 800, 'E': 600, 'F': 500, 'G': 400},
      4,
      [
        ('A-D=1 E-B=0 C-F=1', {'G': (2, true)}),
        ('B-A=1 G-C=0 D-E=1', {'F': (2, true)}),
        ('C-B=.5 F-A=1 D-G=1', {'E': (2, true)}),
      ],
    );
    final r = proposeRound(e, e.sections.single, ids('x'));
    printOnFailure(r.explanations.join('\n'));
    expect(pairsOf(r), containsAll(['C-D', 'B-F']));
  });

  test('29D2 TD TIP: nobody drops past a whole group just for colors', () {
    // A, B and C have 2, D and E have 1. B has met D and E, so making B
    // the odd player for colors would drop B to a 0-point opponent.
    final e = played(
      {
        'A': 1900,
        'B': 1880,
        'C': 1860,
        'D': 1700,
        'E': 1690,
        'F': 1500,
        'G': 1450,
        'H': 1400,
      },
      4,
      [('A-G=1 B-D=1 H-C=0 F-E=0', {}), ('H-A=0 E-B=0 C-G=1 D-F=1', {})],
    );
    final r = proposeRound(e, e.sections.single, ids('x'));
    printOnFailure(r.explanations.join('\n'));
    // Whoever goes down, one leader meets one 1-pointer.
    expect(
      pairsOf(r).where((p) => 'ABC'.contains(p[0]) && 'ABC'.contains(p[2])),
      hasLength(1),
    );
    expect(
      pairsOf(r).where((p) => 'ABC'.contains(p[0]) && 'DE'.contains(p[2])),
      hasLength(1),
    );
  });

  test('no legal pairing of a small field stays closer to its score '
      'groups', () {
    var compared = 0, forced = 0;
    for (var seed = 0; seed < 400; seed++) {
      final rng = Random(seed);
      final n = 4 + rng.nextInt(7), rounds = min(n - 1, 3 + rng.nextInt(3));
      // Requests not to be paired make tight groups common.
      final avoid = <String, Set<String>>{};
      for (var i = 0; i < n; i++) {
        if (rng.nextInt(4) > 0) continue;
        final j = rng.nextInt(n);
        if (j != i) avoid.putIfAbsent('p$i', () => {}).add('p$j');
      }
      var e = Event(
        id: 'e$seed',
        name: 'Random',
        date: '2026-12-21',
        players: [
          for (var i = 0; i < n; i++)
            Player(
              id: 'p$i',
              name: 'P$i',
              rating: rng.nextInt(12) == 0 ? 0 : 1000 + rng.nextInt(900),
              memberId: '1000000$i',
              avoid: avoid['p$i'] ?? const {},
            ),
        ],
        sections: [
          Section(
            id: 's',
            name: 'Open',
            players: [for (var i = 0; i < n; i++) 'p$i'],
            plannedRounds: rounds,
          ),
        ],
      );
      final next = ids('g$seed-');
      final met = <String>{};
      String key(String a, String b) => ([a, b]..sort()).join('/');
      for (var r = 1; r <= rounds; r++) {
        final s = e.sections.single;
        final Round round;
        try {
          round = proposeRound(e, s, next);
        } on TournamentException {
          break; // The requests leave no pairing at all.
        }
        final games = [for (final g in round.games) (g.white, g.black)];
        if (!games.any((g) => met.contains(key(g.$1, g.$2)))) {
          final scores = {
            for (final x in standings(e, s)) x.player.id: x.points,
          };
          bool ok(String a, String b) =>
              !met.contains(key(a, b)) &&
              !e.player(a).avoid.contains(b) &&
              !e.player(b).avoid.contains(a);
          final mine = strays(games, scores);
          final field = [
            for (final (a, b) in games) ...[a, b],
          ];
          final everyone = everyPairing(field, ok).toList();
          expect(everyone, isNotEmpty);
          for (final other in everyone) {
            expect(
              compare(mine, strays(other, scores)),
              lessThanOrEqualTo(0),
              reason:
                  'seed $seed round $r: $games strays $mine, but $other '
                  'strays ${strays(other, scores)}. Scores $scores.\n'
                  '${round.explanations.join('\n')}',
            );
          }
          compared++;
          if (mine.any((x) => x > 1)) forced++;
        }
        final done = round.copy(
          games: [
            for (final g in round.games)
              g.copy(
                outcome: const [
                  Outcome.whiteWin,
                  Outcome.blackWin,
                  Outcome.draw,
                ][rng.nextInt(3)],
              ),
          ],
        );
        for (final g in done.games) {
          met.add(key(g.white, g.black));
        }
        e = e.copy(
          sections: [
            s.copy(rounds: [...s.rounds, done]),
          ],
        );
      }
    }
    // The test means nothing unless hard cases really came up.
    expect(compared, greaterThan(900));
    expect(forced, greaterThan(60));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('27A1: no legal pairing of a small field repeats fewer games', () {
    var compared = 0;
    for (var seed = 0; seed < 300; seed++) {
      final rng = Random(seed);
      final n = 4 + 2 * rng.nextInt(3);
      final avoid = <String, Set<String>>{};
      if (rng.nextBool()) {
        avoid['p${rng.nextInt(n)}'] = {'p${rng.nextInt(n)}'};
      }
      var e = Event(
        id: 'r$seed',
        name: 'Repeats',
        date: '2026-12-21',
        players: [
          for (var i = 0; i < n; i++)
            Player(
              id: 'p$i',
              name: 'P$i',
              rating: 1900 - 40 * i,
              memberId: '1000000$i',
              avoid: {...?avoid['p$i']}..remove('p$i'),
            ),
        ],
        sections: [
          Section(
            id: 's',
            name: 'Open',
            players: [for (var i = 0; i < n; i++) 'p$i'],
            plannedRounds: n + 3,
          ),
        ],
      );
      final next = ids('r$seed-');
      final met = <String, int>{};
      String key(String a, String b) => ([a, b]..sort()).join('/');
      // Third meetings first, then second ones.
      List<int> repeats(Iterable<(String, String)> games) {
        final again = [for (final (a, b) in games) met[key(a, b)] ?? 0];
        return [
          for (final m in [3, 2]) again.where((x) => x == m).length,
          again.where((x) => x == 1).length,
        ];
      }

      for (var r = 1; r <= n + 3; r++) {
        final Round round;
        try {
          round = proposeRound(e, e.sections.single, next);
        } on TournamentException {
          break; // The requests leave no pairing at all.
        }
        final games = [for (final g in round.games) (g.white, g.black)];
        final mine = repeats(games);
        if (mine.any((x) => x > 0)) {
          final field = [
            for (final (a, b) in games) ...[a, b],
          ];
          bool ok(String a, String b) =>
              !e.player(a).avoid.contains(b) && !e.player(b).avoid.contains(a);
          for (final other in everyPairing(field, ok)) {
            expect(
              compare(mine, repeats(other)),
              lessThanOrEqualTo(0),
              reason: 'seed $seed round $r: $games against $other, met $met',
            );
          }
          compared++;
        }
        for (final (a, b) in games) {
          met.update(key(a, b), (x) => x + 1, ifAbsent: () => 1);
        }
        e = e.copy(
          sections: [
            e.sections.single.copy(
              rounds: [
                ...e.sections.single.rounds,
                round.copy(
                  games: [
                    for (final g in round.games)
                      g.copy(
                        outcome: const [
                          Outcome.whiteWin,
                          Outcome.blackWin,
                          Outcome.draw,
                        ][rng.nextInt(3)],
                      ),
                  ],
                ),
              ],
            ),
          ],
        );
      }
    }
    expect(compared, greaterThan(300));
  });
}
