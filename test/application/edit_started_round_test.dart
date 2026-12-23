// Hand edits to a round that is under way: boards with a result keep their
// players, the ones still waiting can change, and so can who has the bye.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/event_check.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/results_view_model.dart';

Matcher refuses(String words) => throwsA(
  isA<TournamentException>().having(
    (e) => e.message,
    'message',
    contains(words),
  ),
);

Future<TournamentController> paired(int players) async {
  final c = TournamentController(SqliteEventRepository(':memory:'));
  addTearDown(c.dispose);
  c.create('Club Open');
  c.importPlayers([
    for (var i = 0; i < players; i++)
      Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 50),
  ]);
  c.addSection('Open', Format.swiss, 4);
  c.post(await c.propose());
  return c;
}

Section open(TournamentController c) => c.event!.sections.single;

void swap(TournamentController c, String a, String b) {
  final s = open(c), r = s.rounds.last;
  final (:games, :byes) = swapInRound(r, a, b);
  c.replacePairing(s.id, r.number, games, 'Swapped', byes: byes);
}

void main() {
  test('waiting boards change around one with a result', () async {
    final c = await paired(8);
    final [first, second, third, _] = open(c).rounds.last.games;
    c.recordResult(first.id, Outcome.whiteWin);
    final locked = open(c).rounds.last.games.first;
    expect(swappablePlayers(open(c).rounds.last), hasLength(6));

    swap(c, second.white, third.white);
    final round = open(c).rounds.last;
    expect(round.games.first.toJson(), locked.toJson());
    expect(round.games[1].white, third.white);
    expect(round.games[2].white, second.white);
    expect(round.games[1].id, isNot(second.id));
    // The result entered before still counts for the board it was given on.
    expect(round.games.where((g) => g.outcome.resolved), hasLength(1));

    final head = c.graph.head;
    expect(
      () => swap(c, first.white, second.black),
      refuses('Board 1 has started'),
    );
    expect(() => swap(c, first.white, first.black), refuses('has started'));
    expect(
      () => c.replacePairing(open(c).id, 1, round.games.skip(1).toList(), 'r'),
      refuses('has started'),
    );
    expect(c.graph.head, head);
    c.undo();
    expect(open(c).rounds.last.games[1].id, second.id);
  });

  test('a request about a board under way does not hold up the rest', () async {
    final c = await paired(8);
    final [first, second, third, _] = open(c).rounds.last.games;
    c.recordResult(first.id, Outcome.draw);
    c.savePlayer(c.event!.player(first.white).copy(avoid: {first.black}));
    c.savePlayer(c.event!.player(second.white).copy(avoid: {third.black}));
    swap(c, second.black, third.white);
    expect(open(c).rounds.last.games[1].black, third.white);
    expect(
      () => swap(c, third.white, third.black),
      refuses('do-not-pair request'),
    );
  });

  test('nobody can be picked once every board has a result', () async {
    final c = await paired(5);
    expect(swappablePlayers(open(c).rounds.last), hasLength(5));
    for (final g in open(c).rounds.last.games) {
      c.recordResult(g.id, Outcome.draw);
    }
    expect(swappablePlayers(open(c).rounds.last), isEmpty);
  });

  test('the bye can go to someone else, and a second one is flagged', () async {
    final c = await paired(5);
    final had = open(c).rounds.last.byes.single;
    final seated = open(c).rounds.last.games.first.black;
    swap(c, seated, had.player);
    var round = open(c).rounds.last;
    expect(round.byes.single.player, seated);
    expect(round.byes.single.points, had.points);
    expect(round.byes.single.allocated, isTrue);
    expect(round.games.first.black, had.player);
    expect(pairingConcerns(c.event!, open(c), 1), isEmpty);

    for (final g in round.games) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
    c.post(await c.propose());
    round = open(c).rounds.last;
    final other = round.byes.single.player;
    expect(other, isNot(seated));
    swap(c, other, seated);
    expect(open(c).rounds.last.byes.single.player, seated);
    final [concern] = [
      for (final f in pairingConcerns(c.event!, open(c), 2))
        if (f.message.contains('full-point bye')) f,
    ];
    expect(concern.players, [seated]);
  });

  test('a round the next one was paired from stays as it is', () async {
    final c = await paired(8);
    final s = open(c);
    // Boards 3 and 4 are still out when round 2 goes up.
    final round = s.rounds.single;
    c.change(
      'Round 2 around unfinished games',
      c.event!.copy(
        sections: [
          s.copy(
            rounds: [
              round.copy(
                games: [
                  for (final (i, g) in round.games.indexed)
                    i < 2 ? g.copy(outcome: Outcome.whiteWin) : g,
                ],
              ),
              Round(number: 2, games: const []),
            ],
          ),
        ],
      ),
    );
    final games = open(c).rounds.first.games;
    expect(
      () => c.replacePairing(
        s.id,
        1,
        swapInRound(open(c).rounds.first, games[2].white, games[3].white).games,
        'r',
      ),
      refuses('later round'),
    );
  });

  test('a requested bye is not traded, and nobody is dropped', () async {
    final c = await paired(6);
    final s = open(c), r = s.rounds.last;
    expect(
      () => c.replacePairing(
        s.id,
        1,
        r.games,
        'r',
        byes: const [ByeAward('p0', 2, 'Bye', allocated: true)],
      ),
      refuses('preserve the participants'),
    );
    final requested = r.copy(byes: const [ByeAward('x', 1, 'Requested bye')]);
    expect(swappablePlayers(requested), isNot(contains('x')));
    expect(swapInRound(requested, 'x', 'p0').byes.single.player, 'x');
  });

  test('a bughouse partnership moves as one', () {
    const games = [
      Game(
        id: 'a',
        white: 'a1',
        whitePartner: 'a2',
        black: 'b1',
        blackPartner: 'b2',
        board: 1,
      ),
      Game(
        id: 'b',
        white: 'c1',
        whitePartner: 'c2',
        black: 'd1',
        blackPartner: 'd2',
        board: 3,
      ),
    ];
    final swapped = swapInRound(
      Round(number: 1, games: games),
      'a1',
      'd1',
    ).games;
    expect(
      [
        for (final g in swapped)
          '${g.white}${g.whitePartner} ${g.black}${g.blackPartner}',
      ],
      ['d1d2 b1b2', 'c1c2 a1a2'],
    );
  });
}
