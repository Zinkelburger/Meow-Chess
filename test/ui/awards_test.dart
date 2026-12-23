import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/prizes.dart';
import 'package:meow_chess/domain/team_standings.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/awards_view.dart';
import 'package:meow_chess/ui/theme.dart';

Json place(int n, String item, {int dollars = 0}) => {
  'id': 'place$n',
  'kind': 'place',
  'place': n,
  'cents': dollars * 100,
  'item': item,
};

/// Four kids, two rounds. Quinn wins both; Zed and Aaron finish on 1 with
/// equal Modified Median and Solkoff, and Zed won first, so Zed is ahead on
/// Cumulative although Aaron sorts first by name.
Event scholastic({bool lastRoundDone = true, List<Json>? prizes}) {
  final players = [
    for (final name in ['Aaron', 'Zed', 'Pat', 'Quinn'])
      Player(id: name.toLowerCase(), name: name, rating: 700),
  ];
  Game game(String id, String w, String b, Outcome o, int board) =>
      Game(id: id, white: w, black: b, board: board, outcome: o);
  return Event(
    id: 'e',
    name: 'November Scholastics',
    date: '2026-11-15',
    players: players,
    sections: [
      Section(
        id: 'u1000',
        name: 'Under 1000',
        players: [for (final p in players) p.id],
        plannedRounds: 2,
        ratingCeiling: 1000,
        rounds: [
          Round(
            number: 1,
            games: [
              game('g1', 'zed', 'pat', Outcome.whiteWin, 1),
              game('g2', 'quinn', 'aaron', Outcome.whiteWin, 2),
            ],
          ),
          Round(
            number: 2,
            games: [
              game('g3', 'aaron', 'pat', Outcome.whiteWin, 1),
              game(
                'g4',
                'quinn',
                'zed',
                lastRoundDone ? Outcome.whiteWin : Outcome.unreported,
                2,
              ),
            ],
          ),
        ],
        prizes: PrizeTable.fromJson({
          'list':
              prizes ??
              [place(1, 'Trophy'), place(2, 'Trophy'), place(3, 'Medal')],
        }),
      ),
    ],
  );
}

void main() {
  test('awards say why less is paid than announced, and only then', () {
    String? note(PrizeTable Function(PrizeTable) change) {
      final e = scholastic(prizes: [place(1, '', dollars: 300)]);
      final s = e.sections.single;
      return reducedPrizes(e, s.copy(prizes: change(s.prizes)));
    }

    expect(note((t) => t), isNull);
    expect(note((t) => t.copy(basedOn: 4)), isNull);
    expect(
      note((t) => t.copy(basedOn: 5)),
      'paying 4/5: 4 entries of the 5 the prizes were based on',
    );
  });

  test('rule 34A: a trophy tie goes by tie-breaks, not by name, even when '
      'equal scores share a place', () {
    final e = scholastic();
    expect(e.useTiebreaks, isFalse);
    final a = allocatePrizes(e, e.sections.single);
    final second = a.lines.firstWhere((l) => l.prize.id == 'place2');
    expect(second.trophyWinner, 'zed');
    expect(
      second.trophyNote,
      startsWith('Tied on 1 with Aaron; ahead of Aaron on Cumulative'),
    );
    final third = a.lines.firstWhere((l) => l.prize.id == 'place3');
    expect(third.trophyWinner, 'aaron');
    expect(third.prize.award, 'Medal');
  });

  test('equal on every tie-break: the director decides by lot', () {
    // Scores from byes: no opponents, so no tie-break can separate them.
    final players = [
      Player(id: 'a', name: 'Aaron', rating: 700),
      Player(id: 'z', name: 'Zed', rating: 700),
    ];
    final e = Event(
      id: 'e',
      name: 'Byes',
      date: '2026-11-15',
      players: players,
      sections: [
        Section(
          id: 's',
          name: 'Under 500',
          players: const ['a', 'z'],
          plannedRounds: 1,
          rounds: [
            Round(
              number: 1,
              games: const [],
              byes: [ByeAward('a', 2, 'test'), ByeAward('z', 2, 'test')],
            ),
          ],
          prizes: PrizeTable.fromJson({
            'list': [place(1, 'Trophy')],
          }),
        ),
      ],
    );
    final rows = awardRows(e, e.sections.single);
    expect(rows.single.lot, isTrue);
    expect(rows.single.detail, contains('decide by lot'));
  });

  test('an award reads as announced, and a plain trophy stays a trophy', () {
    expect(Prize(id: 'x', trophy: true).award, 'Trophy');
    expect(Prize(id: 'x', item: 'Medal').trophy, isTrue);
    final cleared = Prize(id: 'x', item: 'Medal').copy(trophy: false);
    expect(cleared.award, isEmpty);
    expect(cleared.trophy, isFalse);
    final back = Prize.fromJson(Prize(id: 'x', item: 'Plaque').toJson());
    expect(back.award, 'Plaque');
  });

  test('progress says provisional until every result is in', () {
    final playing = scholastic(lastRoundDone: false).sections.single;
    expect(
      awardsProgress(playing).text,
      'Provisional · round 2: 1 game still playing',
    );
    expect(awardsProgress(scholastic().sections.single).text, 'Final');
  });

  test('a tie that pooled two prizes is a line for each who is paid', () {
    final e = scholastic(
      prizes: [
        place(1, '', dollars: 200),
        place(2, '', dollars: 100),
        place(3, '', dollars: 60),
      ],
    );
    final rows = awardRows(e, e.sections.single);
    // Quinn alone on 2; Zed and Aaron share 2nd and 3rd.
    expect(
      [for (final r in rows) (r.winner, r.award, r.points)],
      [('Quinn', r'$200', 4), ('Zed', r'$80', 2), ('Aaron', r'$80', 2)],
    );
    expect(rows[1].detail, contains(r'$160 shared by 2'));
    expect([for (final r in rows) r.again], [false, false, true]);
    expect({for (final r in rows) r.key}, hasLength(3));
  });

  test('pooled cash is paid once and each trophy still names its winner', () {
    final e = scholastic(
      prizes: [
        place(1, 'Trophy', dollars: 60),
        place(2, 'Trophy', dollars: 40),
        place(3, 'Medal', dollars: 20),
      ],
    );
    final rows = awardRows(e, e.sections.single);
    expect(
      [for (final r in rows) (r.winner, r.award)],
      [
        ('Quinn', r'Trophy + $60'),
        ('Zed', r'$30'),
        ('Aaron', r'$30'),
        ('Zed', 'Trophy'),
        ('Aaron', 'Medal'),
      ],
    );
  });

  test('a trophy and shared cash: each line says what that player gets', () {
    // Zed takes the trophy on tie-breaks, and both share its cash.
    final e = scholastic(
      prizes: [
        {
          ...place(1, 'Trophy', dollars: 60),
          'eligible': ['zed', 'aaron'],
        },
      ],
    );
    final rows = awardRows(e, e.sections.single);
    expect(
      [
        for (final r in rows)
          if (r.winner.isNotEmpty) (r.winner, r.award),
      ],
      [('Zed', r'Trophy + $30'), ('Aaron', r'$30')],
    );
  });

  test('a capped player and those who get the rest have their own scores', () {
    // Quinn is unrated and held to $50 of the 1st prize; what is left goes
    // to the next score group with the 2nd.
    final base = scholastic(
      prizes: [place(1, '', dollars: 160), place(2, '', dollars: 100)],
    );
    final s = base.sections.single;
    final e = base.copy(
      players: [
        for (final p in base.players) p.id == 'quinn' ? p.copy(rating: 0) : p,
      ],
      sections: [s.copy(prizes: s.prizes.copy(unratedCapCents: 5000))],
    );
    final section = e.sections.single;
    final rows = awardRows(e, section);
    expect(
      [for (final r in rows) (r.winner, r.award, r.points)],
      [('Quinn', r'$50', 4), ('Zed', r'$105', 2), ('Aaron', r'$105', 2)],
    );
    // The lines come to what the printed sheet pays.
    expect(allocatePrizes(e, section).paidCents, 26000);
  });

  test('teams that pool two prizes are each paid once', () {
    final base = scholastic();
    final s = base.sections.single;
    // Every game drawn, so the two teams are level and pool both prizes.
    final e = base.copy(
      players: [
        for (final p in base.players)
          p.copy(team: p.id == 'aaron' || p.id == 'quinn' ? 'Elm' : 'Oak'),
      ],
      sections: [
        s.copy(
          rounds: [
            Round(
              number: 1,
              games: [
                Game(
                  id: 'g1',
                  white: 'aaron',
                  black: 'zed',
                  board: 1,
                  outcome: Outcome.draw,
                ),
                Game(
                  id: 'g2',
                  white: 'quinn',
                  black: 'pat',
                  board: 2,
                  outcome: Outcome.draw,
                ),
              ],
            ),
          ],
          plannedRounds: 1,
          prizes: PrizeTable.fromJson({
            'list': [
              for (final (n, cents) in [(1, 6000), (2, 4000)])
                {'id': 't$n', 'kind': 'team', 'place': n, 'cents': cents},
            ],
            'teams': const TeamAwards(counting: 2).toJson(),
          }),
        ),
      ],
    );
    final rows = awardRows(e, e.sections.single);
    expect([for (final r in rows) r.award], [r'$50', r'$50']);
    expect({for (final r in rows) r.winner}, {'Elm', 'Oak'});
  });

  group('a tick is for that person, prize and amount', () {
    Future<TournamentController> open(WidgetTester tester, Event e) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = TournamentController(SqliteEventRepository(':memory:'))
        ..create('November Scholastics');
      addTearDown(c.dispose);
      c.change(
        'Load test event',
        c.event!.copy(players: e.players, sections: e.sections),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: meowTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => Column(
                  children: [
                    Text('Summary: ${awardsSummary(c)}'),
                    AwardsBoard(controller: c),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return c;
    }

    Finder ticks([bool? on]) => find.byWidgetPredicate(
      (w) =>
          w is PlainCheckbox &&
          '${w.key}'.contains('handed-') &&
          (on == null || w.value == on),
    );
    Finder settled() => find.byWidgetPredicate(
      (w) => w is PlainCheckbox && '${w.key}'.contains('settled-'),
    );
    final cash = [
      place(1, '', dollars: 200),
      place(2, '', dollars: 100),
      place(3, '', dollars: 60),
    ];
    void correct(TournamentController c, String game, Outcome outcome) {
      final s = c.event!.sections.single;
      c.change(
        'Correct a result',
        c.event!.copy(
          sections: [
            s.copy(
              rounds: [
                for (final r in s.rounds)
                  r.copy(
                    games: [
                      for (final g in r.games)
                        g.id == game ? g.copy(outcome: outcome) : g,
                    ],
                  ),
              ],
            ),
          ],
        ),
      );
    }

    testWidgets('a correction takes it off and says who was paid', (
      tester,
    ) async {
      final c = await open(tester, scholastic(prizes: cash));
      expect(ticks(), findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        await tester.tap(ticks().at(i));
        await tester.pump();
      }
      expect(ticks(true), findsNWidgets(3));
      expect(find.textContaining('Was handed out'), findsNothing);

      // Pat, not Aaron, won round 2: Aaron's share is now Pat's.
      correct(c, 'g3', Outcome.blackWin);
      await tester.pump();
      expect(find.text('Pat'), findsOneWidget);
      expect(find.text(r'Was handed out: $80 to Aaron'), findsOneWidget);
      // Quinn and Zed keep theirs; Pat has been given nothing.
      expect(ticks(true), findsNWidgets(2));
      expect(ticks(false), findsOneWidget);
      expect(find.text('Summary: 1 to settle · 1 to hand out'), findsOneWidget);

      // Undoing the correction puts everything back as it was.
      c.undo();
      await tester.pump();
      expect(ticks(true), findsNWidgets(3));
      expect(find.textContaining('Was handed out'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a changed amount takes it off; Settled clears the old one '
        'and can be taken back', (tester) async {
      final c = await open(tester, scholastic(prizes: cash));
      await tester.tap(ticks().first);
      await tester.pump();
      final s = c.event!.sections.single;
      c.change(
        'Raise the 1st prize',
        c.event!.copy(
          sections: [
            s.copy(
              prizes: PrizeTable.fromJson({
                'list': [place(1, '', dollars: 250), ...cash.skip(1)],
              }),
            ),
          ],
        ),
      );
      await tester.pump();
      expect(ticks(true), findsNothing);
      final was = find.text(r'Was handed out: $200 to Quinn');
      expect(was, findsOneWidget);
      final at = tester.getRect(was);
      await tester.tap(settled());
      await tester.pump();
      // It stays in place, crossed out, until the page is left.
      expect(tester.getRect(was), at);
      expect(tester.widget<PlainCheckbox>(settled()).value, isTrue);
      await tester.tap(settled());
      await tester.pump();
      expect(c.workspaceState.readMap('awards-handed-out'), hasLength(1));
      await tester.tap(settled());
      await tester.pump();
      expect(c.workspaceState.readMap('awards-handed-out'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('settling one of several moves none of them', (tester) async {
      final c = await open(tester, scholastic(prizes: cash));
      for (var i = 0; i < 3; i++) {
        await tester.tap(ticks().at(i));
        await tester.pump();
      }
      final s = c.event!.sections.single;
      c.change(
        'Lower every prize',
        c.event!.copy(
          sections: [
            s.copy(
              prizes: PrizeTable.fromJson({
                'list': [
                  for (final (i, p) in cash.indexed)
                    {...p, 'cents': (3 - i) * 1000},
                ],
              }),
            ),
          ],
        ),
      );
      await tester.pump();
      final was = find.textContaining('Was handed out: ');
      List<(String?, Offset)> shown() => [
        for (var i = 0; i < was.evaluate().length; i++)
          (tester.widget<Text>(was.at(i)).data, tester.getTopLeft(was.at(i))),
      ];
      final before = shown();
      expect(before, hasLength(3));
      await tester.tap(settled().first);
      await tester.pump();
      expect(shown(), before);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('removed prizes still say what was handed out', (tester) async {
      final c = await open(tester, scholastic(prizes: cash));
      await tester.tap(ticks().first);
      await tester.pump();
      final s = c.event!.sections.single;
      c.change(
        'Remove the prizes',
        c.event!.copy(
          sections: [
            s.copy(prizes: PrizeTable.fromJson({'list': <Json>[]})),
          ],
        ),
      );
      await tester.pump();
      expect(find.text(r'Was handed out: $200 to Quinn'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ticks from an earlier version open as a note, not as ticks', (
      tester,
    ) async {
      final c = await open(tester, scholastic(prizes: cash));
      c.workspaceState.writeMap('awards-handed-out', {
        'u1000|place1|quinn': true,
        'u1000|place2+place3|': true,
      });
      c.change('Anything', c.event!.copy(notes: 'x'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(ticks(true), findsNothing);
      final first = c.event!.sections.single.prizes.list;
      expect(
        find.text(
          'Was handed out: ${first[0].title} to Quinn; '
          '${first[1].title} + ${first[2].title}',
        ),
        findsOneWidget,
      );
      await tester.tap(settled());
      await tester.pump();
      expect(c.workspaceState.readMap('awards-handed-out'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  test(
    'before the first result every award is listed and nobody holds one',
    () {
      final e = scholastic(
        prizes: [place(1, 'Trophy'), place(2, '', dollars: 50)],
      );
      final s = e.sections.single;
      for (final rounds in [
        const <Round>[],
        [
          s.rounds.first.copy(
            games: [
              for (final g in s.rounds.first.games)
                g.copy(outcome: Outcome.unreported),
            ],
          ),
        ],
      ]) {
        final before = e.copy(sections: [s.copy(rounds: rounds)]);
        final rows = awardRows(before, before.sections.single);
        expect([for (final r in rows) r.award], ['Trophy', r'$50']);
        expect([for (final r in rows) r.winner], ['', '']);
        expect([for (final r in rows) r.detail], ['', '']);
      }
    },
  );

  testWidgets('Awards list who takes what, and Handed out is remembered', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('November Scholastics');
    addTearDown(c.dispose);
    final e = scholastic();
    c.change(
      'Load test event',
      c.event!.copy(players: e.players, sections: e.sections),
    );
    Future<void> mount() => tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => AwardsBoard(controller: c),
            ),
          ),
        ),
      ),
    );
    await mount();
    expect(tester.takeException(), isNull);
    expect(find.text('Quinn'), findsOneWidget);
    expect(find.text('Zed'), findsOneWidget);
    expect(find.text('Aaron'), findsOneWidget);
    expect(find.text('Medal'), findsOneWidget);
    expect(find.textContaining('ahead of Aaron on Cumulative'), findsOneWidget);
    expect(find.text('Final'), findsOneWidget);

    final zed = find.byKey(const ValueKey('handed-u1000|place2|zed|Trophy'));
    await tester.tap(zed);
    await tester.pump();
    // Leaving Reports and coming back keeps the ticks.
    await tester.pumpWidget(const SizedBox());
    await mount();
    expect(
      tester
          .widget<PlainCheckbox>(
            find.byKey(const ValueKey('handed-u1000|place2|zed|Trophy')),
          )
          .value,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  group('a quad somebody left early', () {
    // Ann beats Samir and loses to Bob; Cal beats Samir... then Samir leaves
    // after one game of his three.
    Event quad({required bool withdrawn}) => Event(
      id: 'e',
      name: 'Quads',
      date: '2026-11-15',
      players: [
        for (final (id, name) in [
          ('a', 'Ann Abbot'),
          ('b', 'Bob Baker'),
          ('c', 'Cal Cole'),
          ('s', 'Samir Haddad'),
        ])
          Player(
            id: id,
            name: name,
            rating: 1500,
            withdrawn: withdrawn && id == 's',
          ),
      ],
      sections: [
        Section(
          id: 'q',
          name: 'Quad 1',
          players: const ['a', 'b', 'c', 's'],
          format: Format.quad,
          rounds: [
            for (final (n, pairs) in [
              [('a', 's', Outcome.whiteWin), ('b', 'c', Outcome.whiteWin)],
              [('c', 'a', Outcome.draw), ('s', 'b', Outcome.blackForfeit)],
              [('a', 'b', Outcome.draw), ('c', 's', Outcome.whiteForfeit)],
            ].indexed)
              Round(
                number: n + 1,
                games: [
                  for (final (i, (w, b, o)) in pairs.indexed)
                    Game(
                      id: 'g$n$i',
                      white: w,
                      black: b,
                      board: i + 1,
                      outcome: o,
                    ),
                ],
              ),
          ],
          prizes: PrizeTable.fromJson({
            'list': [place(1, 'Trophy'), place(2, 'Medal'), place(3, 'Medal')],
          }),
        ),
      ],
    );

    test('says why, and only then', () {
      final e = quad(withdrawn: true);
      expect(
        leftEarly(e, e.sections.single),
        'Samir Haddad left before playing half their games, so games against '
        'them do not count for prizes.',
      );
      final stayed = quad(withdrawn: false);
      expect(leftEarly(stayed, stayed.sections.single), isNull);
      // A Swiss counts every game.
      final swiss = e.sections.single.copy(format: Format.swiss);
      expect(leftEarly(e.copy(sections: [swiss]), swiss), isNull);
    });

    testWidgets('on the board, which writes one point as 1 pt', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = TournamentController(SqliteEventRepository(':memory:'))
        ..create('Quads');
      addTearDown(c.dispose);
      final e = quad(withdrawn: true);
      c.change(
        'Load test event',
        c.event!.copy(players: e.players, sections: e.sections),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: meowTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(child: AwardsBoard(controller: c)),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('awards-left-q')), findsOne);
      // Bob 1½, Ann 1, Cal ½, without the games against Samir.
      expect(
        [
          for (final e
              in find.textContaining(' pt', findRichText: true).evaluate())
            (e.widget as RichText).text.toPlainText(),
        ],
        ['1½ pts', '1 pt', '½ pts'],
      );
    });
  });
}
