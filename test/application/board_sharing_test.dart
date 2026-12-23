// Several sections at their own pace, with players coming, leaving, coming
// back and moving up: no two sections share a board, and a posted game stays
// on the board it was posted on.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/pairing.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

void main() {
  test('random events never put two sections on one board, and no posted '
      'board changes', () async {
    var posted = 0, moved = 0, refused = 0;
    for (var seed = 0; seed < 60; seed++) {
      final rng = Random(seed);
      final c = TournamentController(SqliteEventRepository(':memory:'));
      c.create('Boards $seed');
      var next = 0;
      final count = 2 + rng.nextInt(3);
      for (var i = 0; i < count; i++) {
        c.importPlayers([
          for (var n = 2 + rng.nextInt(9); n > 0; n--)
            Player(
              id: 'p${next++}',
              name: 'Player $next',
              rating: 1000 + rng.nextInt(1200),
            ),
        ]);
        c.addSection('Section $i', Format.swiss, 6);
      }
      T pick<T>(List<T> from) => from[rng.nextInt(from.length)];
      for (var step = 0; step < 40; step++) {
        final was = c.event!;
        final s = pick(was.sections);
        // The games this step may take off their boards.
        var redone = <String>{};
        final action = rng.nextInt(11);
        try {
          switch (action) {
            case 0 || 1 || 2:
              final id = 'p${next++}';
              c.savePlayer(
                Player(
                  id: id,
                  name: 'Player $next',
                  rating: 1000 + rng.nextInt(1200),
                ),
              );
              c.movePlayers([id], s.id);
            case 3:
              c.setWithdrawn([pick(s.players)], true);
            case 4:
              final gone = was.withdrawnIds.toList();
              if (gone.isNotEmpty) c.setWithdrawn([pick(gone)], false);
            case 5:
              final up = pick(was.sections);
              if (up.id != s.id) {
                c.movePlayers([pick(s.players)], up.id, reason: 'Moved up');
              }
            case 10:
              if (was.sections.length > 5) continue;
              c.importPlayers([
                for (var n = 2 + rng.nextInt(5); n > 0; n--)
                  Player(id: 'p${next++}', name: 'Player $next', rating: 1500),
              ]);
              c.addSection('Section $step', Format.swiss, 6);
            case 6 when s.rounds.isNotEmpty:
              final last = s.rounds.last;
              final keep = {
                for (final g in last.games)
                  if (g.outcome.resolved || rng.nextBool()) g.id,
              };
              redone = {
                for (final g in last.games)
                  if (!keep.contains(g.id)) g.id,
              };
              c.repairUnstarted(
                s.id,
                keep.toList(),
                'Late entries',
                late: {for (final b in lateEntries(was, last)) b.player},
              );
            case _ when s.unresolvedRounds.isNotEmpty:
              for (final g in s.rounds.last.games) {
                if (!g.outcome.resolved && rng.nextInt(4) > 0) {
                  c.recordResult(g.id, Outcome.draw);
                }
              }
            case _:
              c.post(await c.propose(sectionId: s.id));
              posted++;
          }
        } on TournamentException catch (e) {
          refused++;
          // A round that cannot be posted for want of a board is the bug.
          expect(e.message, isNot(contains('already reserved')));
        }
        final why = 'seed $seed, step $step, action $action';
        final now = c.event!, out = now.withdrawnIds;
        for (final x in now.sections) {
          for (final y in was.sections) {
            if (x.id == y.id && x.boardStart != y.boardStart) moved++;
          }
        }
        // The boards each section is on, and those its players need next.
        final owner = <int, String>{};
        void take(int board, Section x) =>
            expect(owner.putIfAbsent(board, () => x.id), x.id, reason: why);
        for (final x in now.sections) {
          for (final r in x.unresolvedRounds) {
            final seen = <int>{};
            for (final g in r.games) {
              expect(seen.add(g.board), isTrue, reason: why);
              take(g.board, x);
            }
          }
          for (var b = 0; b < boardsNeeded(x, out: out); b++) {
            take(x.boardStart + b, x);
          }
        }
        final board = {for (final g in now.games) g.id: g.board};
        for (final g in was.games) {
          if (redone.contains(g.id) && !board.containsKey(g.id)) continue;
          expect(board[g.id], g.board, reason: why);
        }
      }
      c.dispose();
    }
    expect(posted, greaterThan(200));
    expect(moved, greaterThan(20));
    expect(refused, lessThan(1200));
  });

  test('an eighth player during round 1, and a fifth, leave every section '
      'where it is', () async {
    for (final n in [7, 4]) {
      final c = TournamentController(SqliteEventRepository(':memory:'));
      addTearDown(c.dispose);
      c.create('Late arrival');
      Iterable<Player> players(String id, int n) => [
        for (var i = 0; i < n; i++)
          Player(id: '$id$i', name: 'Player $id$i', rating: 1900 - i * 20),
      ];
      c.importPlayers(players('a', n).toList());
      c.addSection('Open', Format.swiss, 4);
      c.importPlayers(players('b', 4).toList());
      c.addSection('Reserve', Format.swiss, 4);
      List<int> starts() => [for (final s in c.event!.sections) s.boardStart];
      final laidOut = starts();
      expect(laidOut, n == 7 ? [1, 5] : [1, 3]);
      c.post(await c.propose());
      c.savePlayer(Player(id: 'late', name: 'Webb, Ada', rating: 1500));
      final open = c.event!.sections.first;
      c.movePlayers(['late'], open.id);
      expect(starts(), laidOut);
      if (n.isEven) continue;
      // They play whoever had the bye, on the board kept for that.
      c.repairUnstarted(
        open.id,
        [for (final g in open.rounds.single.games) g.id],
        'Late entry',
        late: {'late'},
      );
      expect(c.event!.sections.first.rounds.single.games.map((g) => g.board), [
        1,
        2,
        3,
        4,
      ]);
    }
  });
}
