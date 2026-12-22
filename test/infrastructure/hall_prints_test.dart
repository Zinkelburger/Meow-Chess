import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';
import 'package:meow_chess/infrastructure/reports.dart';
import 'package:meow_chess/ui/panels.dart';

import '../pdf_geometry.dart';
import '../support.dart' show fixture;

/// A hall with an Open Swiss in round 2, a Reserve still in round 1 and a
/// quad, its names typed both ways round.
Event hall() {
  Player p(String id, String name, int rating) =>
      Player(id: id, name: name, rating: rating, memberId: '1234567$id');
  final players = [
    p('0', 'Gideon Falk', 1900),
    p('1', 'Adams, Zoe', 1850),
    p('2', 'Ann Moss', 1800),
    p('3', 'Baker, Lee', 0),
    p('4', 'Carl Yates', 1500),
    p('5', 'Quinn, Dora', 1450),
    p('6', 'Ed Lamb', 1300),
    p('7', 'Fay North', 1250),
    p('8', 'Gus Oates', 1200),
    p('9', 'Hal Price', 1150),
  ];
  final open = Section(
    id: 'open',
    name: 'Open',
    players: const ['0', '1', '2', '3'],
    rounds: [
      Round(
        number: 1,
        games: const [
          Game(
            id: 'a',
            white: '0',
            black: '2',
            board: 1,
            outcome: Outcome.whiteWin,
          ),
          Game(
            id: 'b',
            white: '3',
            black: '1',
            board: 2,
            outcome: Outcome.draw,
          ),
        ],
      ),
      Round(
        number: 2,
        games: const [
          Game(id: 'c', white: '1', black: '0', board: 1),
          Game(id: 'd', white: '2', black: '3', board: 2),
        ],
      ),
    ],
  );
  final reserve = Section(
    id: 'reserve',
    name: 'Reserve',
    players: const ['4', '5'],
    boardStart: 11,
    rounds: [
      Round(
        number: 1,
        games: const [Game(id: 'e', white: '4', black: '5', board: 11)],
      ),
    ],
  );
  final quad = Section(
    id: 'quad',
    name: 'Quad 1',
    format: Format.quad,
    players: const ['6', '7', '8', '9'],
    boardStart: 21,
  );
  return Event(
    id: 'e',
    name: 'Hall',
    date: '2026-10-03',
    players: players,
    sections: [open, reserve, quad],
  );
}

/// The words of a print, page by page, each in reading order.
List<List<String>> words(Uint8List bytes) => [
  for (final page in pdfPages(bytes)) [for (final r in page.runs) r.text],
];

/// Whether [phrase]'s words follow each other in [page].
bool says(List<String> page, String phrase) =>
    ' ${page.join(' ')} '.contains(' $phrase ');

void main() {
  test('one list by name covers the whole hall, by last name', () async {
    final e = hall();
    final pages = words(
      await reportPdf(e, ReportKind.pairings, alphabetical: true),
    );
    final list = pages.where((p) => says(p, 'by name') || says(p, 'By name'));
    expect(list, hasLength(1));
    final page = list.single;
    // However a name was typed it is filed under its last name.
    final order = [
      'Adams, Zoe',
      'Baker, Lee',
      'Falk, Gideon',
      'Lamb, Ed',
      'Moss, Ann',
      'North, Fay',
      'Oates, Gus',
      'Price, Hal',
      'Quinn, Dora',
      'Yates, Carl',
    ];
    // The first time each name stands in the player column, that is beside
    // its section.
    final text = page.join(' ');
    final at = [
      for (final name in order)
        text.indexOf(RegExp('${RegExp.escape(name)} (Open|Reserve|Quad 1)')),
    ];
    expect(at, everyElement(greaterThan(0)));
    expect([...at]..sort(), at);
    // Section, board, color and opponent, from the round being played.
    expect(text, contains('Adams, Zoe Open, round 2 1 White Falk, Gideon'));
    expect(text, contains('Quinn, Dora Reserve, round 1 11 Black Yates, Carl'));
  });

  test('a section printed alone keeps its list under its own boards', () async {
    final pages = words(
      await reportPdf(
        hall(),
        ReportKind.pairings,
        sectionId: 'open',
        roundNumber: 2,
        alphabetical: true,
      ),
    );
    expect(pages, hasLength(1));
    expect(says(pages.single, 'Round 2 by name'), isTrue);
    expect(says(pages.single, 'Section'), isFalse);
  });

  test('pairing sheets give each player\'s rating', () async {
    final page = words(
      await reportPdf(
        hall(),
        ReportKind.pairings,
        sectionId: 'open',
        roundNumber: 2,
      ),
    ).single;
    expect(says(page, 'Adams, Zoe (1850)'), isTrue);
    expect(says(page, 'Gideon Falk (1900)'), isTrue);
    expect(says(page, 'Baker, Lee (UNR)'), isTrue);
  });

  test('a quad sheet says which board each game is on', () async {
    final e = hall();
    final page = words(
      await reportPdf(e, ReportKind.pairings, sectionId: 'quad'),
    ).single;
    final quad = e.sections.last;
    final boards = {
      for (final r in reportPairingRounds(quad))
        for (final g in r.games) g.board,
    };
    expect(boards, {21, 22});
    for (final board in boards) {
      expect(says(page, 'board $board'), isTrue, reason: '$board');
    }
  });

  testWidgets('a round printed for all sections has the quads, and says which '
      'sections have no such round', (tester) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final dock = DockController(tournament: c);
    addTearDown(dock.dispose);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (at) {
            context = at;
            return const SizedBox();
          },
        ),
      ),
    );
    showPrint(context, hall(), roundNumber: 2, dock: dock);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: dock.panel)));
    final panel = tester.widget<PrintPanel>(find.byType(PrintPanel));
    expect(panel.roundNumbers!.keys, {'open', 'quad'});
    final note = tester.widget<Text>(
      find.byKey(const ValueKey('print-left-out')),
    );
    expect(note.data, contains('Reserve'));
    expect(note.data, isNot(contains('Quad 1')));
    // The sheets themselves hold what the panel says they hold.
    final pages = await tester.runAsync(
      () => reportPdf(
        panel.event,
        ReportKind.pairings,
        roundNumber: panel.roundNumber,
        roundNumbers: panel.roundNumbers,
      ),
    );
    final printed = words(pages!);
    expect(printed, hasLength(2));
    expect(printed.any((p) => says(p, 'Quad 1')), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  test('a posted quad prints the same boards as an unposted one', () async {
    final e = hall();
    final quad = e.sections.last;
    final posted = quad.copy(rounds: [proposeRound(e, quad, () => 'g')]);
    Future<List<List<String>>> sheet(Section s) async => words(
      await reportPdf(
        e.copy(sections: [s]),
        ReportKind.pairings,
        roundNumbers: {s.id: s.rounds.length},
      ),
    );
    expect(await sheet(posted), await sheet(quad));
  });
}
