import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/application/tournament_controller_core.dart'
    show LadderCommands;
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/trf.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/infrastructure/tournament_tools.dart';

import '../dbf_reader.dart' show readDbf;
import 'dbf_byte_contract_test.dart' show syntheticEvent, syntheticPlayer;
import 'rating_contract_test.dart' show today;

/// What a section record says of its section: its FIDE mark, its own dates,
/// how many rounds it may report, and whether it is in the report at all.

Round _round(int number, String white, String black, Outcome outcome) => Round(
  number: number,
  games: [
    Game(
      id: '$white-$number',
      white: white,
      black: black,
      board: number.isOdd ? 1 : 2,
      outcome: outcome,
    ),
  ],
);

/// Two sections of two, each with one finished round.
Event _event({
  Section Function(Section)? open,
  Section Function(Section)? reserve,
}) {
  Section same(Section s) => s;
  Section section(String id, String name, String a, String b) => Section(
    id: id,
    name: name,
    players: [a, b],
    plannedRounds: 1,
    rounds: [_round(1, a, b, Outcome.whiteWin)],
  );
  return syntheticEvent(
    players: [for (var i = 1; i <= 4; i++) syntheticPlayer(i)],
    sections: [
      (open ?? same)(section('o', 'Open', 'p1', 'p2')),
      (reserve ?? same)(section('r', 'Reserve', 'p3', 'p4')),
    ],
  );
}

List<Map<String, String>> _sections(Event e) =>
    readDbf(ratingPackage(e, today: today)['TSEXPORT.DBF']!).$2;

void main() {
  test('S_FIDE marks the FIDE-rated section and only that one', () {
    final e = _event(
      open: (s) => s.copy(fideRated: true, timeControl: 'G/90;+30'),
    );
    expect(
      [for (final s in _sections(e)) (s['S_SEC_NAME'], s['S_FIDE'])],
      [('Open', 'Y'), ('Reserve', 'N')],
    );
  });

  test('a section still waiting for its results is not left out', () {
    // Reserve has a game under way and no result yet. It must hold the
    // report back, not vanish from it.
    final e = _event(
      reserve: (s) =>
          s.copy(rounds: [_round(1, 'p3', 'p4', Outcome.unreported)]),
    );
    expect(ratingPreflight(e, today: today), isNotEmpty);
    expect([
      for (final i in ratingIssues(e, today: today))
        if (i.message.contains('left out')) i.message,
    ], isEmpty);
    // With no game to wait for, it is left out, and the director is told.
    final byes = _event(
      reserve: (s) => s.copy(
        rounds: [
          Round(
            number: 1,
            games: const [],
            byes: const [ByeAward('p3', 1, 'Requested bye')],
          ),
        ],
      ),
    );
    expect(ratingPreflight(byes, today: today), isEmpty);
    expect(
      ratingIssues(byes, today: today).map((i) => i.message),
      contains(allOf(contains('Reserve'), contains('left out'))),
    );
    expect([for (final s in _sections(byes)) s['S_SEC_NAME']], ['Open']);
  });

  test('32 rounds are reported and 33 refused', () {
    Event of(int rounds) => _event(
      open: (s) => s.copy(
        plannedRounds: rounds,
        rounds: [
          for (var r = 1; r <= rounds; r++)
            _round(
              r,
              r.isOdd ? 'p1' : 'p2',
              r.isOdd ? 'p2' : 'p1',
              Outcome.draw,
            ),
        ],
      ),
    );
    expect(ratingPreflight(of(32), today: today), isEmpty);
    expect(_sections(of(32)).first['S_TOT_RNDS'], '32');
    expect(
      ratingPreflight(of(33), today: today).where((m) => m.contains('Open')),
      isNotEmpty,
    );
    expect(
      () => ratingPackage(of(33), today: today),
      throwsA(isA<TournamentException>()),
    );
  });

  group('a section\'s own dates', () {
    Event weekend({String start = '', String end = ''}) => _event(
      reserve: (s) => s.copy(startDate: start, endDate: end),
    ).copy(date: '2024-02-23', endDate: '2024-02-25');

    test('go in its record, and the event\'s in every other', () {
      expect(
        [
          for (final s in _sections(
            weekend(start: '2024-02-24', end: '2024-02-24'),
          ))
            (s['S_BEG_DATE'], s['S_END_DATE']),
        ],
        [('20240223', '20240225'), ('20240224', '20240224')],
      );
      // Either may be left to the event.
      expect(
        [
          for (final s in _sections(weekend(start: '2024-02-24')))
            (s['S_BEG_DATE'], s['S_END_DATE']),
        ].last,
        ('20240224', '20240225'),
      );
    });

    test('outside the event stop the report, naming the section', () {
      for (final (start, end) in [
        ('2024-02-22', ''),
        ('', '2024-02-26'),
        ('2024-02-26', ''),
      ]) {
        final issues = ratingIssues(
          weekend(start: start, end: end),
          today: today,
        ).where((i) => i.blocking).toList();
        expect(issues, hasLength(1), reason: '$start to $end');
        expect(issues.single.message, contains('Reserve'));
        final repair = issues.single.repairs.single;
        expect((repair.id, repair.field), ('r', 'startDate'));
      }
    });

    test('are the tournament dates of its FIDE report', () {
      final e = weekend(start: '2024-02-24', end: '2024-02-24');
      final lines = writeTrf(e, e.sections.last).split(RegExp(r'[\r\n]+'));
      expect(
        [
          for (final code in ['042', '052'])
            lines.firstWhere((l) => l.startsWith(code)).substring(4),
        ],
        ['2024/02/24', '2024/02/24'],
      );
    });

    test('are stored only when they differ, and must be real and in order', () {
      final e = weekend(start: '2024-02-24');
      expect(e.sections.first.toJson().keys, isNot(contains('startDate')));
      expect(e.sections.first.toJson().keys, isNot(contains('endDate')));
      final back = Event.fromJson(e.toJson()).sections.last;
      expect((back.startDate, back.endDate), ('2024-02-24', ''));
      validateEvent(e);
      for (final bad in [
        weekend(start: '2024-02-30'),
        weekend(start: '2024-02-25', end: '2024-02-24'),
      ]) {
        expect(() => validateEvent(bad), throwsA(isA<TournamentException>()));
      }
    });

    test('are told in History', () {
      expect(
        describeChanges(weekend(), weekend(end: '2024-02-24')).single,
        allOf(contains('Reserve'), contains('2024-02-24')),
      );
    });

    test('are set by automation', () async {
      final directory = Directory.systemTemp.createTempSync('meow-dates-');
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
      final created = await tools.call('create_section', {
        'name': 'Open',
        'players': <String>[],
        'format': 'swiss',
        'plannedRounds': 3,
        'boardStart': 1,
        'startDate': '2026-10-11',
        'expectedRevision': tools.event.revision,
      });
      expect(tools.event.sections.single.startDate, '2026-10-11');
      Future<void> set(Map<String, Object?> args) =>
          tools.call('update_section', {
            'sectionId': created['section']['id'],
            ...args,
            'expectedRevision': tools.event.revision,
          });
      await set({'endDate': '2026-10-12'});
      expect(tools.event.sections.single.startDate, '2026-10-11');
      expect(tools.event.sections.single.endDate, '2026-10-12');
      await set({'startDate': ''});
      expect(tools.event.sections.single.startDate, isEmpty);
      await expectLater(
        set({'startDate': '2026-10-13'}),
        throwsA(isA<TournamentException>()),
      );
    });
  });

  test(
    'every game of a ladder is reported, past the rounds it was made with',
    () {
      final c = TournamentController(SqliteEventRepository(':memory:'));
      addTearDown(c.dispose);
      c.change(
        'Ladder',
        syntheticEvent(
          players: [for (var i = 1; i <= 4; i++) syntheticPlayer(i)],
          sections: [
            Section(
              id: 'l',
              name: 'Ladder',
              players: const ['p1', 'p2', 'p3', 'p4'],
              format: Format.ladder,
            ),
          ],
        ),
      );
      for (var i = 0; i < 5; i++) {
        c.recordLadderGame('l', 'p2', 'p1', Outcome.whiteWin);
      }
      c.recordLadderGame('l', 'p4', 'p3', Outcome.draw);
      final e = c.event!;
      expect(ratingPreflight(e, today: today), isEmpty);
      final files = ratingPackage(e, today: today);
      expect(_sections(e).single['S_TOT_RNDS'], '5');
      final rows = {
        for (final row in readDbf(files['TDEXPORT.DBF']!).$2)
          row['D_PAIR_NUM']: [
            for (var r = 1; r <= 5; r++) row['D_RND${'$r'.padLeft(2, '0')}'],
          ],
      };
      expect(rows, hasLength(4));
      expect(rows['1'], everyElement('W2W'));
    },
  );
}
