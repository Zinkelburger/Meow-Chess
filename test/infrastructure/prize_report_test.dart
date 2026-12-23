import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/reports.dart';
import 'package:meow_chess/infrastructure/tournament_tools.dart';

import '../pdf_geometry.dart';

Event event() {
  final players = [
    Player(id: 'a', name: 'Ann', rating: 2100),
    Player(id: 'b', name: 'Bob', rating: 1900),
    Player(id: 'c', name: 'Cal', rating: 1700),
  ];
  return Event(
    id: 'e',
    name: 'Club Open',
    date: '2026-10-09',
    players: players,
    sections: [
      Section(
        id: 's',
        name: 'Open',
        players: ['a', 'b', 'c'],
        plannedRounds: 1,
        rounds: [
          Round(
            number: 1,
            games: [
              Game(
                id: 'g',
                white: 'a',
                black: 'b',
                board: 1,
                outcome: Outcome.draw,
              ),
            ],
            byes: const [ByeAward('c', 0, 'none')],
          ),
        ],
        prizes: PrizeTable.fromJson({
          'list': [
            {'id': '1', 'kind': 'place', 'place': 1, 'cents': 20000},
            {'id': '2', 'kind': 'place', 'place': 2, 'cents': 10000},
            {
              'id': 'u',
              'label': 'Top Under 1800',
              'kind': 'under',
              'max': 1800,
              'cents': 5000,
              'trophy': true,
            },
          ],
        }),
      ),
    ],
  );
}

void main() {
  test('the text report lists prizes, awards and the pooling', () {
    final text = prizeReport(event());
    expect(text, contains('Open — 3 entries'));
    expect(text, contains('pooled: Ann \$150; Bob \$150'));
    expect(text, contains('Top Under 1800'));
    expect(text, contains('Cal'));
    expect(text, contains('trophy: Cal'));
    expect(text, contains('Total paid: \$350'));
    expect(text, contains('2 players tied at 0.5 (Ann; Bob) for 1st + 2nd: '));
  });

  test('the PDF report prints a page per section', () async {
    final bytes = await reportPdf(event(), ReportKind.prizes);
    expect(bytes, isNotEmpty);
    await expectLater(
      reportPdf(
        event().copy(sections: [event().sections.single.copy(players: [])]),
        ReportKind.prizes,
      ),
      throwsA(isA<TournamentException>()),
    );
  });

  test('the table by player names a trophy, not only its place', () async {
    final e = event();
    final s = e.sections.single;
    final won = e.copy(
      sections: [
        s.copy(
          prizes: PrizeTable.fromJson({
            'list': [
              {'id': '1', 'kind': 'place', 'place': 1, 'item': 'Trophy'},
            ],
          }),
        ),
      ],
    );
    final words = [
      for (final page in pdfPages(await reportPdf(won, ReportKind.prizes)))
        for (final run in page.runs) run.text,
    ].join(' ');
    final byPlayer = words.substring(
      words.indexOf('Awards'),
      words.indexOf('How the prizes were allocated'),
    );
    expect(byPlayer, contains('1st trophy'));
  });

  test('no amount is broken across lines, whatever stands beside it', () async {
    final names = [
      for (var i = 0; i < 9; i++)
        'Bartholomew Featherstonehaugh-Cholmondeley $i',
    ];
    final players = [
      for (final (i, name) in names.indexed)
        Player(id: '$i', name: name, rating: 1700),
    ];
    final e = Event(
      id: 'e',
      name: 'Big Open',
      date: '2026-10-09',
      players: players,
      sections: [
        Section(
          id: 's',
          name: 'Open',
          players: [for (final p in players) p.id],
          plannedRounds: 1,
          rounds: [
            Round(
              number: 1,
              games: const [],
              byes: [for (final p in players) ByeAward(p.id, 2, 'test')],
            ),
          ],
          prizes: PrizeTable.fromJson({
            'list': [
              {'id': '1', 'kind': 'place', 'place': 1, 'cents': 150000},
              {'id': '2', 'kind': 'place', 'place': 2, 'cents': 125050},
              {
                'id': 'u',
                'label': 'Top scorer from the northern counties under 1800',
                'kind': 'under',
                'max': 1800,
                'cents': 112500,
              },
            ],
          }),
        ),
      ],
    );
    // Each amount as printed on its prize's own line of the table.
    final pages = pdfPages(await reportPdf(e, ReportKind.prizes));
    Iterable<String> beside(String prize) => [
      for (final page in pages)
        for (final at in page.runs.where((r) => r.text == prize && r.x0 < 42))
          for (final r in page.runs)
            if ((r.y - at.y).abs() < 1) r.text,
    ];
    expect(beside('1st'), contains(r'$1,500'));
    expect(beside('2nd'), contains(r'$1,250.50'));
    expect(beside('Top'), contains(r'$1,125'));
  });

  test(
    'before the first result the report names prizes, not winners',
    () async {
      final e = event();
      final s = e.sections.single;
      final before = e.copy(
        sections: [
          s.copy(
            rounds: [
              s.rounds.single.copy(
                games: [
                  s.rounds.single.games.single.copy(
                    outcome: Outcome.unreported,
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final text = prizeReport(before);
      expect(text, contains('Top Under 1800'));
      expect(text, contains(r'$200'));
      for (final name in ['Ann', 'Bob', 'Cal']) {
        expect(text, isNot(contains(name)));
      }
      final printed = {
        for (final page in pdfPages(await reportPdf(before, ReportKind.prizes)))
          for (final r in page.runs) r.text,
      };
      expect(printed, contains(r'$200'));
      expect(printed.intersection({'Ann', 'Bob', 'Cal'}), isEmpty);
    },
  );

  test('history describes a changed prize table', () {
    final before = event();
    final after = before.copy(
      sections: [before.sections.single.copy(prizes: PrizeTable.fromJson({}))],
    );
    expect(describeChanges(before, after), ['Open: prize table changed']);
  });

  test('automation sets and reads the prize table', () async {
    final directory = Directory.systemTemp.createTempSync('meow-prizes-');
    final tools = TournamentTools(directory.path);
    addTearDown(() {
      tools.close();
      directory.deleteSync(recursive: true);
    });
    await tools.call('create_event', {
      'path': 'open.meow',
      'name': 'Open',
      'date': '2026-10-10',
    });
    await tools.call('add_players', {
      'players': [
        {'name': 'Ann', 'rating': 2100},
        {'name': 'Bob', 'rating': 1900},
      ],
      'expectedRevision': tools.event.revision,
    });
    final created = await tools.call('create_section', {
      'name': 'Open',
      'players': [for (final p in tools.event.players) p.id],
      'format': 'swiss',
      'plannedRounds': 3,
      'boardStart': 1,
      'expectedRevision': tools.event.revision,
    });
    final sectionId = created['section']['id'];
    await expectLater(
      tools.call('update_section', {
        'sectionId': sectionId,
        'prizes': {
          'list': [
            {'id': 'x', 'kind': 'mystery', 'cents': 100},
          ],
        },
        'expectedRevision': tools.event.revision,
      }),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('kind'),
        ),
      ),
    );
    await tools.call('update_section', {
      'sectionId': sectionId,
      'prizes': {
        'basedOn': 4,
        'list': [
          {'id': '1', 'kind': 'place', 'place': 1, 'cents': 10000},
        ],
      },
      'expectedRevision': tools.event.revision,
    });
    expect(tools.event.sections.single.prizes.toJson()['basedOn'], 4);
    final report = await tools.call('prize_report', {'sectionId': sectionId});
    final section = (report['sections'] as List).single;
    expect(section['entries'], 2);
    expect(section['payoutPercent'], 50);
    expect(section['prizes'], hasLength(1));
    expect(section['explanations'], isNotEmpty);
    await expectLater(
      tools.call('prize_report', {'sectionId': 'nope'}),
      throwsA(isA<TournamentException>()),
    );
  });

  test('the awards sheet has a page only for sections with prizes', () async {
    final e = event(), s = e.sections.single;
    Section bare(String id) =>
        Section(id: id, name: 'Quad $id', players: s.players, plannedRounds: 1);
    Set<String> words(List<PdfPage> pages) => {
      for (final page in pages)
        for (final r in page.runs) r.text,
    };
    final alone = pdfPages(await reportPdf(e, ReportKind.prizes)).length;
    final mixed = e.copy(sections: [bare('7'), s, bare('8')]);
    final pages = pdfPages(await reportPdf(mixed, ReportKind.prizes));
    expect(pages, hasLength(alone));
    expect(words(pages), isNot(contains('announced')));
    // Asked for by itself, or with no prizes anywhere, a section says so.
    for (final only in [
      await reportPdf(mixed, ReportKind.prizes, sectionId: '7'),
      await reportPdf(e.copy(sections: [bare('7')]), ReportKind.prizes),
    ]) {
      expect(words(pdfPages(only)), contains('announced'));
    }
  });
}
