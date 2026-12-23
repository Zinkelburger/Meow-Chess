import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';
import 'package:meow_chess/domain/standings.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

import '../dbf_reader.dart';

/// A Swiss of [count] members with the details a rating report needs.
TournamentController swiss({
  int count = 6,
  int rounds = 3,
  Format format = Format.swiss,
}) {
  final c = TournamentController(SqliteEventRepository(':memory:'));
  c.create('Late entries');
  c.importPlayers([
    for (var i = 0; i < count; i++)
      Player(
        id: 'p$i',
        name: 'Given$i Family$i',
        rating: 1900 - i * 50,
        memberId: '${12000000 + i}',
        state: 'MA',
      ),
  ]);
  c.addSection('Open', format, rounds);
  c.change(
    'Report details',
    c.event!.copy(
      tdId: '12345678',
      affiliateId: 'A6012345',
      city: 'Boston',
      state: 'MA',
      zip: '02116',
      timeControl: 'G/60 d5',
    ),
  );
  return c;
}

Section open(TournamentController c) => c.event!.sections.single;

Future<void> post(TournamentController c) async => c.post(await c.propose());

void finish(TournamentController c) {
  for (final g in open(c).rounds.last.games) {
    if (!g.outcome.resolved) c.recordResult(g.id, Outcome.whiteWin);
  }
}

Player walkIn(String id, {String memberId = '12999999'}) => Player(
  id: id,
  name: 'Walk In',
  rating: 1500,
  memberId: memberId,
  state: 'MA',
);

Matcher refuses(String text) => throwsA(
  isA<TournamentException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  group('a new player added to a section is one step', () {
    test('before it is paired, and after, with the byes chosen', () async {
      final c = swiss();
      addTearDown(c.dispose);
      var head = c.graph.head;
      c.addPlayer(walkIn('early', memberId: ''), open(c).id);
      expect(open(c).players, contains('early'));
      expect(c.graph.back, head);
      expect(c.undoLabel, 'Add Walk In to Open');
      expect(c.event!.transitions, isEmpty);
      expect(
        summarizeStep(
          c.repository.snapshot(head!),
          c.repository.snapshot(c.graph.head!),
        ),
        (title: 'Added Walk In to Open', context: ''),
      );

      await post(c);
      finish(c);
      await post(c);
      head = c.graph.head;
      final before = c.event!;
      c.addPlayer(walkIn('late'), open(c).id, lateByes: const {1: 0});
      expect(c.event!.player('late').byes, {1: 0, 2: 1});
      expect(
        [
          for (final r in open(c).rounds)
            r.byes.singleWhere((b) => b.player == 'late').points,
        ],
        [0, 1],
      );
      expect(summarizeStep(before, c.event!).title, 'Added Walk In to Open');
      expect(
        describeChanges(before, c.event!).join('\n'),
        isNot(contains(': added')),
      );
      expect(c.graph.back, head);
      c.undo();
      expect(c.event!.players.any((p) => p.id == 'late'), isFalse);
      expect(open(c).toJson(), before.sections.single.toJson());
    });

    test('and nothing is saved when either half is refused', () async {
      final c = swiss(count: 4, format: Format.roundRobin);
      addTearDown(c.dispose);
      await post(c);
      final head = c.graph.head;
      expect(
        () => c.addPlayer(walkIn('late'), open(c).id),
        refuses('has started'),
      );
      expect(
        () => c.addPlayer(walkIn('twin', memberId: '12000000'), open(c).id),
        refuses('belongs to Given0 Family0'),
      );
      expect(c.graph.head, head);
      expect(c.event!.players, hasLength(4));
    });
  });

  test('a late entry joins while the round is being played', () async {
    final c = swiss();
    addTearDown(c.dispose);
    await post(c);
    // One result in; the other boards are still playing.
    c.recordResult(open(c).rounds.single.games.first.id, Outcome.draw);
    c.savePlayer(walkIn('late'));
    c.movePlayers(['late'], open(c).id);

    final s = open(c);
    expect(s.players, contains('late'));
    expect(s.format, Format.swiss);
    expect(c.event!.transitions, isEmpty);
    final bye = s.rounds.single.byes.singleWhere((b) => b.player == 'late');
    expect((bye.points, bye.reason, bye.allocated), (1, 'Late entry', false));
    expect(c.event!.player('late').byes, {1: 1});
    expect(
      standings(c.event!, s).firstWhere((r) => r.player.id == 'late').points,
      1,
    );

    finish(c);
    await post(c);
    final second = open(c).rounds.last;
    expect(
      second.games.any((g) => g.white == 'late' || g.black == 'late') ||
          second.byes.any((b) => b.player == 'late'),
      isTrue,
    );
    finish(c);
    await post(c);
    finish(c);

    expect(ratingPreflight(c.event!), isEmpty);
    final rows = readDbf(ratingPackage(c.event!)['TDEXPORT.DBF']!).$2;
    final late = rows.singleWhere((r) => r['D_MEM_ID'] == '12999999');
    expect(late['D_RND01'], 'H0');
    expect(late['D_PAIR_NUM'], '7');
  });

  test(
    'missed rounds take the byes chosen, or what the bye rules allow',
    () async {
      final c = swiss(count: 6, rounds: 4);
      addTearDown(c.dispose);
      c.change(
        'Announce byes',
        c.event!.copy(
          sections: [
            open(c).copy(byeRules: ByePolicy.fromJson({'lastHalfByeRound': 1})),
          ],
        ),
      );
      await post(c);
      finish(c);
      await post(c);
      c.savePlayer(walkIn('late'));
      c.savePlayer(walkIn('later', memberId: '12999998'));
      // Half-point byes were announced through round 1 only.
      c.enterLate(['late'], open(c).id);
      expect(
        [
          for (final r in open(c).rounds)
            r.byes.singleWhere((b) => b.player == 'late').points,
        ],
        [1, 0],
      );
      // The director's choice wins; one the bye rules forbid is refused.
      c.movePlayers(['later'], open(c).id, lateByes: const {1: 0});
      expect(
        [
          for (final r in open(c).rounds)
            r.byes.singleWhere((b) => b.player == 'later').points,
        ],
        [0, 0],
      );
      c.savePlayer(walkIn('last', memberId: '12999997'));
      expect(
        () => c.enterLate(['last'], open(c).id, byes: const {2: 1}),
        refuses('through round 1'),
      );
      expect(
        () => c.enterLate(['last'], open(c).id, byes: const {3: 0}),
        refuses('posted 2 rounds'),
      );
      expect(open(c).players, isNot(contains('last')));
    },
  );

  test('the undo step names each walk-up\'s byes when they differ', () async {
    final c = swiss(count: 6, rounds: 4);
    addTearDown(c.dispose);
    c.change(
      'Announce byes',
      c.event!.copy(
        sections: [
          open(c).copy(byeRules: ByePolicy.fromJson({'maxHalfByes': 1})),
        ],
      ),
    );
    await post(c);
    // One walk-up has already asked for the one half-point bye allowed.
    c.savePlayer(walkIn('late').copy(name: 'Ann Late'));
    c.savePlayer(
      walkIn(
        'booked',
        memberId: '12999998',
      ).copy(name: 'Bea Booked', byes: const {4: 1}),
    );
    c.enterLate(['late', 'booked'], open(c).id);
    final points = {
      for (final b in open(c).rounds.single.byes) b.player: b.points,
    };
    expect(points['late'], 1);
    expect(points['booked'], 0);
    expect(
      c.undoLabel,
      contains(
        'Enter 2 players late in Open (byes: Ann Late round 1 ½; '
        'Bea Booked round 1 0)',
      ),
    );

    // The same byes for everyone are listed once.
    c.undo();
    c.savePlayer(c.event!.player('booked').copy(byes: const {}));
    c.enterLate(['late', 'booked'], open(c).id);
    expect(
      c.undoLabel,
      contains('Enter 2 players late in Open (byes: round 1 ½)'),
    );
  });

  test('a missed-round bye can be changed afterwards', () async {
    final c = swiss();
    addTearDown(c.dispose);
    await post(c);
    c.savePlayer(walkIn('late'));
    c.enterLate(['late'], open(c).id);
    int points() =>
        open(c).rounds.first.byes.singleWhere((b) => b.player == 'late').points;

    c.reserveBye('late', 1, 0);
    expect(points(), 0);
    expect(c.event!.player('late').byes, {1: 0});
    c.reserveBye('late', 1, 1);
    expect(points(), 1);
    expect(() => c.reserveBye('late', 1, 2), refuses('zero or half a point'));
    expect(
      () => c.reserveBye('late', 1, -1),
      refuses('zero, half or one point'),
    );
    expect(() => c.cancelBye('late', 1), refuses('not cancelled'));
    // A round that was played is corrected through its game.
    final playing = open(c).rounds.first.games.first.white;
    expect(() => c.reserveBye(playing, 1, 1), refuses('has a game in it'));
    expect(c.event!.transitions, isEmpty);
  });

  test('a started round robin or quad takes no late entry', () async {
    for (final format in [Format.roundRobin, Format.quad]) {
      final c = swiss(count: 4, format: format);
      addTearDown(c.dispose);
      await post(c);
      c.savePlayer(walkIn('late'));
      final before = c.event!.encode();
      expect(
        () => c.movePlayers(['late'], open(c).id, reason: 'Late'),
        refuses('has no place for another player'),
      );
      expect(c.event!.encode(), before);
    }
  });

  test('before round 1 a player simply joins the section', () {
    final c = swiss();
    addTearDown(c.dispose);
    c.savePlayer(walkIn('early'));
    c.movePlayers(['early'], open(c).id);
    expect(open(c).players, contains('early'));
    expect(c.event!.player('early').byes, isEmpty);
    expect(
      () => c.enterLate(['early'], open(c).id),
      refuses('not been paired'),
    );
  });

  test(
    'a late entrant combined before round 1 starts is paired, not given a bye',
    () async {
      final c = swiss(count: 5);
      addTearDown(c.dispose);
      await post(c);
      c.savePlayer(walkIn('late'));
      c.enterLate(['late'], open(c).id);
      expect(c.event!.player('late').byes.keys, [1]);
      final from = open(c).id;
      c.addSection('Combined', Format.swiss, 3);
      final into = c.event!.sections.firstWhere((s) => s.id != from).id;
      expect((await c.combineSections([from], into)).paired, true);
      // The bye went with the discarded round.
      expect(c.event!.player('late').byes, isEmpty);
      final round = open(c).rounds.single;
      expect(round.byes.where((b) => b.player == 'late'), isEmpty);
      expect(
        round.games.where((g) => g.white == 'late' || g.black == 'late'),
        hasLength(1),
      );
    },
  );

  test('a quad or ladder waiting for its rounds still pairs', () async {
    final c = swiss(count: 4, format: Format.quad);
    addTearDown(c.dispose);
    c.change(
      'Rounds left unset by a registration list',
      c.event!.copy(sections: [open(c).copy(roundsUnset: true)]),
    );
    await post(c);
    expect(open(c).rounds, hasLength(1));
  });

  test('a late entry never gets more half-point byes than announced', () async {
    final c = swiss(rounds: 5);
    addTearDown(c.dispose);
    c.change(
      'Limit half-point byes',
      c.event!.copy(
        sections: [open(c).copy(byeRules: const ByePolicy(maxHalfByes: 1))],
      ),
    );
    for (var i = 0; i < 3; i++) {
      await post(c);
      finish(c);
    }
    c.savePlayer(walkIn('late'));
    final revision = c.event!.revision;
    // Asked for by hand, one too many is refused and nothing is changed.
    expect(
      () => c.enterLate(['late'], open(c).id, byes: {1: 1, 2: 1}),
      throwsA(isA<TournamentException>()),
    );
    expect(c.event!.revision, revision);
    expect(open(c).players, isNot(contains('late')));
    // Left to the app, the rest score zero.
    c.enterLate(['late'], open(c).id);
    expect(c.event!.player('late').byes, {1: 1, 2: 0, 3: 0});
    expect(
      standings(
        c.event!,
        open(c),
      ).firstWhere((r) => r.player.id == 'late').points,
      1,
    );
  });

  test('the round 1 coin toss is recorded with the first round posted, and '
      'every later section uses it', () async {
    final c = swiss();
    addTearDown(c.dispose);
    expect(c.event!.colorToss, ColorToss.none);
    await post(c);
    final toss = c.event!.colorToss;
    expect(toss, isNot(ColorToss.none));
    // On file, not worked out afresh: a reopened event has the same one.
    expect(Event.decode(c.event!.encode()).colorToss, toss);
    c.importPlayers([
      for (var i = 0; i < 4; i++)
        Player(id: 'r$i', name: 'Late$i Section$i', rating: 1200 - i * 50),
    ]);
    final [id] = c.createSections(
      [for (var i = 0; i < 4; i++) 'r$i'],
      format: Format.swiss,
      name: 'Reserve',
      rounds: 3,
    );
    c.post(await c.propose(sectionId: id));
    final boards = c.event!.sections.last.rounds.single.games.toList()
      ..sort((a, b) => a.board.compareTo(b.board));
    expect(
      boards.first.white == 'r0',
      toss == ColorToss.higherWhite,
      reason: 'r0 is the higher rated on board 1',
    );
    expect(c.event!.colorToss, toss);
  });

  test('a late entry plays whoever has the bye, and one Undo takes it '
      'back', () async {
    final c = swiss(count: 7);
    addTearDown(c.dispose);
    await post(c);
    c.recordResult(open(c).rounds.single.games.first.id, Outcome.draw);
    final odd = open(c).rounds.single.byes.single.player;
    c.savePlayer(walkIn('late'));
    c.enterLate(['late'], open(c).id);
    final before = c.event!.copy(revision: 0).encode();
    final games = open(c).rounds.single.games;
    c.repairUnstarted(
      open(c).id,
      [for (final g in games) g.id],
      'Late entry',
      late: {'late'},
    );
    final r = open(c).rounds.single;
    expect(
      r.games.take(3).map((g) => g.toJson()),
      games.map((g) => g.toJson()),
    );
    expect({r.games.last.white, r.games.last.black}, {'late', odd});
    expect(r.byes, isEmpty);
    expect(c.event!.player('late').byes, isEmpty);
    c.undo();
    expect(c.event!.copy(revision: 0).encode(), before);
  });

  test('a late entry who asked for the bye keeps it when the round is '
      'paired again', () async {
    final c = swiss();
    addTearDown(c.dispose);
    await post(c);
    c.savePlayer(walkIn('asked').copy(byes: const {1: 1}));
    c.savePlayer(walkIn('late', memberId: '12999998'));
    c.enterLate(['asked', 'late'], open(c).id);
    final byes = {
      for (final b in open(c).rounds.single.byes) b.player: b.reason,
    };
    expect(byes, {'asked': lateRequestedBye, 'late': lateEntryBye});
    await c.repairRound(open(c).id);
    final r = open(c).rounds.single;
    expect(r.byes.singleWhere((b) => b.player == 'asked').points, 1);
    expect(c.event!.player('asked').byes, {1: 1});
    expect(c.event!.player('late').byes, isEmpty);
  });

  test('a second section keeps its boards when a late entry is paired beside '
      'it', () async {
    final c = swiss(count: 9);
    addTearDown(c.dispose);
    final all = open(c);
    c.change(
      'Two sections',
      c.event!.copy(
        sections: [
          all.copy(players: all.players.take(5).toList()),
          Section(
            id: 'reserve',
            name: 'Reserve',
            players: all.players.skip(5).toList(),
            plannedRounds: 3,
            boardStart: 3,
          ),
        ],
      ),
    );
    await post(c);
    c.savePlayer(walkIn('late'));
    c.enterLate(['late'], all.id);
    Section first() => c.event!.sections.first;
    // A third game needs a board, and Reserve is on 3 and 4.
    expect(first().boardStart, 5);
    final games = first().rounds.single.games;
    expect(games.map((g) => g.board), [1, 2]);
    c.repairUnstarted(
      all.id,
      [for (final g in games) g.id],
      'Late entry',
      late: {'late'},
    );
    expect(first().rounds.single.games.map((g) => g.board), [1, 2, 5]);
    expect(c.event!.sections.last.rounds.single.games.map((g) => g.board), [
      3,
      4,
    ]);
    // The next round is all on the new boards, and posts.
    for (final s in c.event!.sections) {
      for (final g in s.rounds.last.games) {
        c.recordResult(g.id, Outcome.draw);
      }
    }
    await post(c);
    expect(first().rounds.last.games.map((g) => g.board), [5, 6, 7]);
  });

  test('a player moved up between rounds leaves the sections in board '
      'order', () async {
    final c = swiss(count: 9);
    addTearDown(c.dispose);
    final all = open(c);
    c.change(
      'Two sections',
      c.event!.copy(
        sections: [
          all.copy(players: all.players.take(5).toList()),
          Section(
            id: 'reserve',
            name: 'Reserve',
            players: all.players.skip(5).toList(),
            plannedRounds: 3,
            boardStart: 3,
          ),
        ],
      ),
    );
    await post(c);
    for (final g in c.event!.games.toList()) {
      c.recordResult(g.id, Outcome.draw);
    }
    c.movePlayers(['p5'], all.id, reason: 'Moved up');
    expect(c.event!.sections.map((s) => s.boardStart), [1, 4]);
    await post(c);
    List<int> boards(Section s) => [
      for (final g in s.rounds.last.games) g.board,
    ];
    expect(c.event!.sections.map(boards), [
      [1, 2, 3],
      [4],
    ]);
  });
}
