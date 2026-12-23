// Result slips for players to sign, and the prints that changed beside them:
// results on a reprinted sheet, ratings in the list by name, and a crosstable
// of sixteen on one page.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/reports.dart';
import 'package:meow_chess/infrastructure/result_slips.dart';
import 'package:pdf/widgets.dart' as pw;

import '../pdf_geometry.dart';
import '../print_fixtures.dart';

void main() {
  pw.Font ttf(String name) => pw.Font.ttf(
    ByteData.sublistView(File('assets/fonts/$name.ttf').readAsBytesSync()),
  );
  final font = ttf('Inter-Regular'), bold = ttf('Inter-SemiBold');
  Future<List<({PdfPage page, String text})>> pages(
    Event event,
    ReportKind kind, {
    int? round,
    bool a4 = false,
    bool alphabetical = false,
  }) async => [
    for (final page in pdfPages(
      await reportPdf(
        event,
        kind,
        roundNumber: round,
        a4: a4,
        alphabetical: alphabetical,
        font: font,
        bold: bold,
      ),
    ))
      (page: page, text: [for (final r in page.runs) r.text].join(' ')),
  ];

  test('one slip for each board without a result, ten to a page', () async {
    var event = printSwiss();
    for (final a4 in [false, true]) {
      final sheets = await pages(event, ReportKind.slips, a4: a4);
      expect(sheets, hasLength(3), reason: 'thirty boards');
      expect(layoutProblems([for (final p in sheets) p.page]), isEmpty);
      expect('Board'.allMatches(sheets.first.text), hasLength(10));
      expect(sheets.first.text, contains('White won'));
      expect(sheets.first.text, contains('Black signs'));
    }
    // A board whose result is in needs no slip.
    final s = event.sections.single, last = s.rounds.last;
    event = event.copy(
      sections: [
        s.copy(
          rounds: [
            ...s.rounds.take(2),
            last.copy(
              games: [
                last.games.first.copy(outcome: Outcome.draw),
                ...last.games.skip(1),
              ],
            ),
          ],
        ),
      ],
    );
    final boards = resultSlipBoards(event);
    expect(boards, hasLength(29));
    expect(boards.first.game.board, 2);
  });

  test('a quad gives slips for every round still to play, by round', () {
    final boards = resultSlipBoards(printQuad());
    expect([for (final b in boards) b.round.number], [2, 2, 3, 3]);
  });

  test('two sections share pages, and rounds stay together', () {
    final a = printQuad(), b = printRoundRobin();
    final both = a.copy(
      players: b.players,
      sections: [...a.sections, ...b.sections],
    );
    final numbers = [for (final x in resultSlipBoards(both)) x.round.number];
    expect(numbers, [...numbers]..sort());
  });

  test('with nothing left to play it says so instead of a blank page', () {
    final event = printSwiss(played: 2);
    final s = event.sections.single;
    final done = event.copy(
      sections: [
        s.copy(rounds: [s.rounds.first]),
      ],
    );
    expect(
      reportPdf(done, ReportKind.slips),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('already has its result'),
        ),
      ),
    );
    expect(
      reportPdf(
        event.copy(sections: [s.copy(rounds: const [])]),
        ReportKind.slips,
      ),
      throwsA(isA<TournamentException>()),
    );
  });

  test('a very long name shrinks onto its line', () async {
    final event = printSwiss(count: 4, played: 1);
    final long = event.copy(
      players: [
        for (final p in event.players)
          p.copy(name: '${p.name} ${'Featherstonehaugh ' * 4}'.trim()),
      ],
    );
    final sheets = await pages(long, ReportKind.slips);
    expect(sheets, hasLength(1));
    expect(layoutProblems([for (final p in sheets) p.page]), isEmpty);
  });

  test('a sheet printed again shows the results already in', () async {
    final event = printSwiss(count: 8);
    // Round 1 is played, round 3 is not.
    String halfWord(String text) => text.replaceAll(RegExp('[^½]'), '');
    final played = await pages(event, ReportKind.pairings, round: 1);
    final waiting = await pages(event, ReportKind.pairings, round: 3);
    final draws = event.sections.single.rounds.first.games
        .where((g) => g.outcome == Outcome.draw)
        .length;
    expect(draws, greaterThan(0));
    expect(halfWord(played.single.text), hasLength(draws * 2));
    expect(halfWord(waiting.single.text), isEmpty);
  });

  test('the list by name gives the opponent\'s rating', () async {
    final event = printSwiss(count: 8);
    final list = await pages(
      event,
      ReportKind.pairings,
      round: 3,
      alphabetical: true,
    );
    final text = list.map((p) => p.text).join(' ');
    final byName = text.substring(text.indexOf('by name'));
    expect(RegExp(r'\((\d{4}|UNR|NEW)\)').allMatches(byName), hasLength(8));
  });

  test('a crosstable of sixteen fits one page', () async {
    final sheets = await pages(printSwiss(count: 16), ReportKind.crosstable);
    expect(sheets, hasLength(1));
    expect(layoutProblems([for (final p in sheets) p.page]), isEmpty);
  });
}
