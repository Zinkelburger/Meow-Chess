import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/scoreboard.dart';
import 'package:meow_chess/domain/standings.dart';
import 'package:meow_chess/domain/trf.dart';
import 'package:meow_chess/domain/trf_read.dart' show TrfFile;
import 'package:meow_chess/infrastructure/reports.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/infrastructure/tournament_tools.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/player_format.dart';
import 'package:meow_chess/ui/players_view_model.dart';

import 'pairing_sheets_test.dart' show pdfText;

// The same section read off every surface: the crosstable on screen, the
// printed sheets, the text and CSV exports, the scoreboard, Find player, the
// automation tools and the TRF. Each must give a player the same number,
// place, score and bye.

Game game(
  String id,
  String white,
  String black,
  Outcome outcome, {
  int board = 1,
  int leg = 1,
  String whitePartner = '',
  String blackPartner = '',
}) => Game(
  id: id,
  white: white,
  black: black,
  board: board,
  leg: leg,
  outcome: outcome,
  whitePartner: whitePartner,
  blackPartner: blackPartner,
);

Event event(
  Section section, {
  required List<Player> players,
  bool useTiebreaks = false,
  List<Section> others = const [],
}) => Event(
  id: 'e',
  name: 'Club',
  date: '2026-11-14',
  timeControl: 'G/90;+30',
  useTiebreaks: useTiebreaks,
  players: players,
  sections: [section, ...others],
);

/// A FIDE Swiss entered lowest rated first, three players level on points
/// and split by tie-breaks, while the event itself shares places.
Event fide() => event(
  players: [
    Player(id: 'd', name: 'Dov', rating: 1700, fideStandard: 1700),
    Player(id: 'c', name: 'Cid', rating: 1800, fideStandard: 1800),
    Player(id: 'b', name: 'Bea', rating: 1900, fideStandard: 1900),
    Player(id: 'a', name: 'Ada', rating: 2000, fideStandard: 2000),
    Player(id: 'e', name: 'Eli', rating: 1600, fideStandard: 1600),
  ],
  Section(
    id: 's',
    name: 'Open',
    players: const ['d', 'c', 'b', 'a', 'e'],
    fideRated: true,
    fideOrder: const ['a', 'b', 'c', 'd', 'e'],
    plannedRounds: 2,
    rounds: [
      Round(
        number: 1,
        games: [
          game('g1', 'a', 'c', Outcome.whiteWin),
          game('g2', 'd', 'b', Outcome.blackWin, board: 2),
        ],
        byes: const [
          ByeAward('e', 2, 'Pairing-allocated bye', allocated: true),
        ],
      ),
      Round(
        number: 2,
        games: [
          game('g3', 'c', 'e', Outcome.whiteWin),
          game('g4', 'b', 'd', Outcome.draw, board: 2),
        ],
        byes: const [ByeAward('a', 0, 'Requested bye')],
      ),
    ],
  ),
);

/// Two tied partnerships whose members' names interleave, and a bye.
Event bughouse({bool useTiebreaks = false}) => event(
  useTiebreaks: useTiebreaks,
  players: [
    for (final (id, name) in [
      ('a', 'Ann'),
      ('b', 'Bo'),
      ('c', 'Cy'),
      ('d', 'Di'),
      ('e', 'Ed'),
      ('f', 'Flo'),
    ])
      Player(id: id, name: name, rating: 1500),
  ],
  Section(
    id: 's',
    name: 'Open',
    format: Format.bughouse,
    unrated: true,
    players: const ['a', 'b', 'c', 'd', 'e', 'f'],
    partners: const [
      ['a', 'd'],
      ['b', 'c'],
      ['e', 'f'],
    ],
    plannedRounds: 1,
    rounds: [
      Round(
        number: 1,
        games: [
          game(
            'g1',
            'a',
            'b',
            Outcome.draw,
            whitePartner: 'd',
            blackPartner: 'c',
          ),
        ],
        byes: const [
          ByeAward('e', 2, 'Odd team', allocated: true),
          ByeAward('f', 2, 'Odd team', allocated: true),
        ],
      ),
    ],
  ),
);

/// Both colors each round, with a full-point bye worth both games.
Event doubles() => event(
  players: [
    for (final (i, name) in ['Ann', 'Bo', 'Cy'].indexed)
      Player(id: 'p$i', name: name, rating: 1500 - i),
  ],
  Section(
    id: 's',
    name: 'Open',
    players: const ['p0', 'p1', 'p2'],
    doubleGames: true,
    plannedRounds: 1,
    rounds: [
      Round(
        number: 1,
        games: [
          game('g1', 'p0', 'p1', Outcome.whiteWin),
          game('g2', 'p1', 'p0', Outcome.draw, leg: 2),
        ],
        byes: const [ByeAward('p2', 4, 'Odd player', allocated: true)],
      ),
    ],
  ),
);

/// XR carries the point X won before re-entering (28S5).
Event reentry() => event(
  players: [
    Player(id: 'p', name: 'Pat', rating: 1600),
    Player(id: 'x', name: 'Xan', rating: 1500, withdrawn: true),
    Player(id: 'xr', name: 'Xan again', rating: 1500, reentryOf: 'x'),
  ],
  Section(
    id: 's',
    name: 'Open',
    players: const ['p', 'x', 'xr'],
    plannedRounds: 2,
    rounds: [
      Round(
        number: 1,
        games: [game('g1', 'p', 'x', Outcome.blackWin)],
        byes: const [ByeAward('xr', 1, 'Re-entry half-point bye')],
      ),
      Round(
        number: 2,
        games: [game('g2', 'xr', 'p', Outcome.draw)],
        byes: const [ByeAward('x', 0, 'Withdrawn')],
      ),
    ],
  ),
);

/// Mo won a game in Reserve and then moved up into Open.
Event moved() => event(
  players: [
    for (final (id, name, rating) in [
      ('a', 'Ann', 2000),
      ('b', 'Bo', 1900),
      ('m', 'Mo', 1700),
      ('r', 'Ray', 1500),
      ('t', 'Tia', 1400),
    ])
      Player(id: id, name: name, rating: rating),
  ],
  Section(
    id: 's',
    name: 'Open',
    players: const ['a', 'b', 'm'],
    plannedRounds: 2,
    rounds: [
      Round(number: 1, games: [game('g1', 'a', 'b', Outcome.whiteWin)]),
      Round(
        number: 2,
        games: [game('g2', 'm', 'a', Outcome.draw)],
        byes: const [ByeAward('b', 1, 'Requested bye')],
      ),
    ],
  ),
  others: [
    Section(
      id: 'low',
      name: 'Reserve',
      players: const ['r', 't'],
      plannedRounds: 2,
      boardStart: 5,
      rounds: [
        Round(
          number: 1,
          games: [game('g3', 'm', 'r', Outcome.whiteWin, board: 5)],
          byes: const [ByeAward('t', 1, 'Requested bye')],
        ),
      ],
    ),
  ],
);

final fixtures = <String, Event Function()>{
  'a FIDE Swiss': fide,
  'bughouse': bughouse,
  'bughouse ranked by tie-breaks': () => bughouse(useTiebreaks: true),
  'double games': doubles,
  're-entries': reentry,
  're-entries ranked by tie-breaks': () => reentry().copy(useTiebreaks: true),
  'a section move': moved,
};

/// `#`, `Pts` and the round cells of each player in the text crosstable.
Map<String, ({int number, String points, String row})> textRows(
  Event e,
  Section s, {
  required bool wall,
}) {
  final text = wall
      ? wallChart(e, sectionId: s.id)
      : crosstable(e, sectionId: s.id);
  return {
    for (final id in s.players)
      id: () {
        final line = text
            .split('\n')
            .singleWhere(
              (l) => RegExp(
                '^ *\\d+  ${RegExp.escape(e.player(id).name)}( \\(withdrawn\\))?  ',
              ).hasMatch(l),
            );
        final columns = line.trim().split(RegExp(r' {2,}'));
        return (
          number: int.parse(columns[0]),
          points: columns[3].split(' ').first,
          row: line,
        );
      }(),
  };
}

void main() {
  for (final MapEntry(key: name, value: build) in fixtures.entries) {
    group(name, () {
      final e = build();
      final s = e.sections.first;
      final layout = layoutRoster(
        e,
        sectionId: s.id,
        standingsOnly: true,
        query: '',
        prizeStandings: false,
        order: CrosstableOrder.standings,
      );
      final table = layout.tables[s.id]!;

      test(
        'the screen, the paper and the scoreboard list the same places',
        () async {
          final printed = reportStandings(e, s);
          expect(
            [for (final r in printed) (r.player.id, r.place)],
            [for (final p in layout.order) (p.id, layout.places[p.id])],
          );
          final sheet = pdfText(await reportPdf(e, ReportKind.standings));
          // The PDF helper drops the spaces between words.
          expect(
            sheet,
            stringContainsInOrder([
              for (final r in printed)
                '${r.place}${r.player.name.replaceAll(' ', '')}',
            ]),
          );
          final board = scoreboardTables(
            e,
            const ScoreboardSettings(pairings: false),
          ).firstWhere((t) => t.section == s.name);
          expect(
            [for (final r in board.rows) (r[1], r[0], r[3])],
            [
              for (final r in printed)
                (r.player.name, '${r.rank}', scoreText(r.points)),
            ],
          );
        },
      );

      test('the charts and exports give the same numbers and scores', () {
        for (final wall in [false, true]) {
          final rows = textRows(e, s, wall: wall);
          for (final id in s.players) {
            expect(rows[id]!.number, layout.numbers[id], reason: id);
            expect(rows[id]!.points, scoreText(table[id]!.points), reason: id);
          }
        }
        final csv = standingsCsv(e, sectionId: s.id).split('\r\n').skip(1);
        for (final line in csv.where((l) => l.isNotEmpty)) {
          final cells = line.split(',');
          final id = e.players.singleWhere((p) => p.name == cells[2]).id;
          expect(cells[1], '${layout.numbers[id]}');
          expect(cells[4], scoreText(table[id]!.points));
        }
        // The running total ends at the score.
        for (final id in s.players) {
          expect(
            cumulativeScores(e, s, id).last,
            table[id]!.points,
            reason: id,
          );
        }
      });

      test('a bye has one mark on screen and on paper', () {
        var byes = 0;
        for (final r in s.rounds) {
          for (final b in r.byes) {
            byes++;
            final (mark, _) = roundCellText(e, e.player(b.player), s, r.number);
            expect(
              crosstableCell(e, r, b.player, layout.numbers, section: s),
              mark,
            );
          }
        }
        expect(byes, isPositive);
      });

      test('automation reports the same numbers, places and scores', () async {
        final folder = Directory.systemTemp.createTempSync('meow-agree-');
        final path = '${folder.path}/event.meow';
        SqliteEventRepository(path)
          ..commit(e, expectedRevision: 0, action: 'Fixture')
          ..close();
        final tools = TournamentTools(folder.path);
        addTearDown(() {
          tools.close();
          folder.deleteSync(recursive: true);
        });
        await tools.call('open_event', {'path': 'event.meow'});
        final answer = await tools.call('standings', {});
        final rows = (answer['sections'] as List).first['rows'] as List;
        expect(
          [
            for (final r in rows)
              (r['playerId'], r['pairingNumber'], r['place'], r['points']),
          ],
          [
            for (final p in layout.order)
              (
                p.id,
                layout.numbers[p.id],
                layout.places[p.id],
                table[p.id]!.points,
              ),
          ],
        );
      });

      testWidgets('Find player gives the same number, score and seat', (
        tester,
      ) async {
        final c = TournamentController(SqliteEventRepository(':memory:'))
          ..create('Club');
        addTearDown(c.dispose);
        c.change(
          'Fixture',
          c.event!.copy(
            players: e.players,
            sections: e.sections,
            useTiebreaks: e.useTiebreaks,
            timeControl: e.timeControl,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LookupPanel(controller: c, onClose: () {}),
            ),
          ),
        );
        final last = s.rounds.last;
        for (final id in s.players) {
          final p = e.player(id);
          await tester.enterText(
            find.byKey(const ValueKey('lookup-query')),
            '#${layout.numbers[id]}',
          );
          await tester.pump();
          final card = find.byKey(ValueKey('lookup-$id'));
          expect(card, findsOneWidget);
          Finder says(String text) =>
              find.descendant(of: card, matching: find.text(text));
          expect(
            says(
              'Pairing #${layout.numbers[id]} · Score ${halves(table[id]!.points)}',
            ),
            findsOneWidget,
            reason: id,
          );
          if (p.withdrawn) continue;
          final seats = roundSeats(last, id);
          if (seats.isEmpty) {
            final points = last.byes.singleWhere((b) => b.player == id).points;
            expect(
              find.descendant(
                of: card,
                matching: find.textContaining(
                  points == 0 ? 'no points' : '${halves(points)} point',
                ),
              ),
              findsOneWidget,
              reason: id,
            );
          } else {
            expect(
              find.descendant(
                of: card,
                matching: find.textContaining(
                  'Board ${seats.first.game.board} · '
                  '${seats.first.white ? 'White' : 'Black'}',
                ),
              ),
              findsOneWidget,
              reason: id,
            );
            expect(
              find.descendant(
                of: card,
                matching: find.textContaining(
                  'vs ${e.player(seats.first.opponent).name}',
                ),
              ),
              findsOneWidget,
              reason: id,
            );
          }
        }
        await tester.pumpWidget(const SizedBox());
      });
    });
  }

  test('the TRF gives the numbers, places and scores on screen', () {
    final e = fide(), s = e.sections.single;
    final layout = layoutRoster(
      e,
      sectionId: s.id,
      standingsOnly: true,
      query: '',
      prizeStandings: false,
    );
    // Three players on one point, whom the FIDE tie-breaks do not leave in
    // one shared place.
    final level = [
      for (final row in layout.tables[s.id]!.values)
        if (row.points == 2) row.place,
    ];
    expect(level, hasLength(3));
    expect(level.toSet().length, greaterThan(1));
    expect(layout.tiebreakColumns, isNotEmpty);
    expect(layout.numbers, {'a': 1, 'b': 2, 'c': 3, 'd': 4, 'e': 5});
    final file = TrfFile.parse(writeTrf(e, s));
    for (final r in file.players) {
      final id = e.players.singleWhere((p) => r.name.contains(p.name)).id;
      expect(r.rank, layout.numbers[id]);
      // The file has no way to write a shared place; the number is the same.
      expect(r.place, layout.tables[s.id]![id]!.rank);
      expect(layout.places[id], endsWith('${r.place}'));
      expect(r.points, layout.tables[s.id]![id]!.points);
    }
  });

  test('equal scores share a place, listed in tie-break order', () {
    // Zed beat the stronger field, Abe the weaker: level on points, Zed
    // ahead on tie-breaks, and the event shares places.
    final e = event(
      players: [
        for (final (id, name) in [
          ('a', 'Abe'),
          ('z', 'Zed'),
          ('m', 'Max'),
          ('n', 'Nat'),
        ])
          Player(id: id, name: name, rating: 1500),
      ],
      Section(
        id: 's',
        name: 'Open',
        players: const ['a', 'z', 'm', 'n'],
        plannedRounds: 2,
        rounds: [
          Round(
            number: 1,
            games: [
              game('g1', 'a', 'n', Outcome.whiteWin),
              game('g2', 'z', 'm', Outcome.whiteWin, board: 2),
            ],
          ),
          Round(
            number: 2,
            games: [
              game('g3', 'a', 'z', Outcome.draw),
              game('g4', 'm', 'n', Outcome.whiteWin, board: 2),
            ],
          ),
        ],
      ),
    );
    final s = e.sections.single;
    final rows = standings(e, s);
    expect(
      [for (final r in rows) (r.player.name, r.place)],
      [('Zed', 'T-1'), ('Abe', 'T-1'), ('Max', '3'), ('Nat', '4')],
    );
    expect(
      [for (final r in standings(e.copy(useTiebreaks: true), s)) r.place],
      ['1', '2', '3', '4'],
    );
  });

  test('bughouse partners are listed together and share their place', () {
    for (final ranked in [false, true]) {
      final e = bughouse(useTiebreaks: ranked);
      expect(
        [
          for (final r in standings(e, e.sections.single))
            (r.player.name, r.place),
        ],
        [
          ('Ed', 'T-1'),
          ('Flo', 'T-1'),
          ('Ann', 'T-3'),
          ('Di', 'T-3'),
          ('Bo', 'T-3'),
          ('Cy', 'T-3'),
        ],
      );
    }
  });

  test(
    'a player who moved away keeps a numbered row in the old chart',
    () async {
      final e = moved(), low = e.sections.last;
      expect(chartNumbers(e, low), {'r': 1, 't': 2, 'm': 3});
      final text = crosstable(e, sectionId: 'low');
      // Ray's opponent is a number, not a name that breaks the columns.
      expect(text, contains(RegExp(r'Ray .* L3b 0')));
      expect(text, contains(RegExp(r'  3  Mo \(moved to Open\) .* W1w 1')));
      for (final kind in [ReportKind.crosstable, ReportKind.wallChart]) {
        final pdf = pdfText(await reportPdf(e, kind, sectionId: 'low'));
        expect(pdf, contains('MomovedtoOpen'), reason: '$kind');
      }
      expect(
        pdfText(await reportPdf(e, ReportKind.crosstable, sectionId: 'low')),
        contains('L3b'),
      );
      // In Open, Mo's running total starts from the point won in Reserve.
      expect(cumulativeScores(e, e.sections.first, 'm'), [2, 3]);
      expect(cumulativeScores(e, low, 'm'), [2]);
    },
  );

  test(
    'a fixed schedule looks up the first round a player has not finished',
    () {
      final s = Section(
        id: 'q',
        name: 'Quad',
        format: Format.quad,
        players: const ['a', 'b', 'c', 'd'],
        rounds: [
          Round(
            number: 1,
            games: [
              game('g1', 'a', 'd', Outcome.whiteWin),
              game('g2', 'b', 'c', Outcome.unreported, board: 2),
            ],
          ),
          Round(
            number: 2,
            games: [
              game('g3', 'c', 'a', Outcome.unreported),
              game('g4', 'd', 'b', Outcome.unreported, board: 2),
            ],
          ),
        ],
      );
      expect(currentRound(s, 'a')!.number, 2);
      expect(currentRound(s, 'b')!.number, 1);
    },
  );
}
