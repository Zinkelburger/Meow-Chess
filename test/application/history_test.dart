import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/recovery.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import '../support.dart';

TournamentController blank() {
  final c = TournamentController(SqliteEventRepository(':memory:'));
  c.create('History');
  c.importPlayers([Player(id: 'a', name: 'Ann')]);
  return c;
}

void note(TournamentController c, String text) =>
    c.savePlayer(c.event!.player('a').copy(notes: text));

void main() {
  test('going back and changing something keeps the old line as a branch', () {
    final c = blank();
    addTearDown(c.dispose);
    final start = c.graph.head!;
    note(c, 'B');
    note(c, 'C');
    final c3 = c.graph.head!;
    c.undo();
    c.undo();
    note(c, 'D');
    expect(c.event!.player('a').notes, 'D');
    final graph = c.graph;
    expect(graph.nodes[graph.head]!.parent, start);
    expect(graph.children[start], hasLength(2));
    expect(graph.style(c3), NodeStyle.branch);
    c.restore(c3);
    expect(c.event!.player('a').notes, 'C');
    expect(c.graph.head, c3);
  });

  test('forward follows the line most recently visited', () {
    final c = blank();
    addTearDown(c.dispose);
    note(c, 'B');
    final b = c.graph.head!;
    c.undo();
    note(c, 'D');
    final d = c.graph.head!;
    c.undo();
    expect(c.graph.forward, d);
    expect(c.redoLabel, 'Edit Ann');
    c.restore(b);
    c.undo();
    expect(c.graph.forward, b);
    c.redo();
    expect(c.event!.player('a').notes, 'B');
    expect(c.canRedo, false);
  });

  test('redoing a step by hand returns to its node instead of a twin', () {
    final c = blank();
    addTearDown(c.dispose);
    note(c, 'B');
    final b = c.graph.head!, count = c.graph.nodes.length;
    c.undo();
    note(c, 'B');
    expect(c.graph.head, b);
    expect(c.graph.nodes.length, count);
  });

  test('moves advance the revision and are written to the activity log', () {
    final c = blank();
    addTearDown(c.dispose);
    note(c, 'B');
    final revision = c.event!.revision;
    c.undo();
    c.redo();
    expect(c.event!.revision, revision + 2);
    expect(c.repository.history().take(2).map((h) => h['action']), [
      'Redo Edit Ann',
      'Undo Edit Ann',
    ]);
    expect(c.repository.load()!.encode(), c.event!.encode());
  });

  test('one result undoes freely; rolling back more play asks first', () async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post(await c.propose());
    final paired = c.graph.head!;
    final games = c.event!.games.toList();
    c.recordResult(games[0].id, Outcome.whiteWin);
    c.recordResult(games[1].id, Outcome.draw);
    expect(c.lossesTo(c.graph.back!), isEmpty);
    expect(c.lossesTo(paired), ['Quad 1 round 1: 2 results']);
    final before = c.event!.encode();
    expect(() => c.restore(paired), throwsA(isA<TournamentException>()));
    expect(c.event!.encode(), before);
    c.restore(paired, acceptLosses: true);
    expect(c.event!.games.every((g) => g.outcome == Outcome.unreported), true);
    // Nothing is lost for good: forward returns to the results.
    expect(c.lossesTo(c.graph.forward!), isEmpty);
    c.redo();
    c.redo();
    expect(c.event!.games.take(2).map((g) => g.outcome), [
      Outcome.whiteWin,
      Outcome.draw,
    ]);
  });

  test('undoing a round start warns, and redo brings the start back', () async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post(await c.propose());
    c.startRound(c.event!.sections.first.id);
    final started = c.event!.sections.first.rounds.single.startedAt;
    expect(c.lossesTo(c.graph.back!), ['Quad 1 round 1: the round start']);
    c.undo(acceptLosses: true);
    expect(c.event!.sections.first.rounds.single.startedAt, isNull);
    c.redo();
    expect(c.event!.sections.first.rounds.single.startedAt, started);
  });

  test('removing a played round is always a warning', () async {
    // A Swiss round: a quad's goes back to its fixed schedule instead (see
    // quad_lifecycle_test.dart).
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final unpaired = c.graph.head!;
    c.post(await c.propose());
    c.recordResult(c.event!.games.first.id, Outcome.blackWin);
    expect(c.lossesTo(unpaired), [
      'Quad 1 round 1: the round is removed, 1 result',
    ]);
  });

  test('a practice copy cannot go back to before it was copied', () async {
    final dir = Directory.systemTemp.createTempSync('meow-history-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final real = fixture(path: p.join(dir.path, 'real.meow'));
    final copyPath = p.join(dir.path, 'copy.meow');
    real.repository.backup(copyPath);
    real.dispose();
    await markPracticeCopy(copyPath);
    final copy = TournamentController(SqliteEventRepository(copyPath));
    addTearDown(copy.dispose);
    expect(copy.undo, throwsA(isA<TournamentException>()));
    expect(copy.event!.practice, true);
  });

  test('graph keeps the current line in lane 0 with branches beside it', () {
    final c = blank();
    addTearDown(c.dispose);
    final fork = c.graph.head!;
    note(c, 'side 1');
    note(c, 'side 2');
    c.restore(fork);
    note(c, 'main');
    final rows = c.graph.rows;
    expect(rows.map((r) => r.node.id), [
      for (final id in c.graph.nodes.keys.toList()..sort((a, b) => b - a)) id,
    ]);
    final main = rows.first,
        forkRow = rows.firstWhere((r) => r.node.id == fork);
    expect(main.lane, 0);
    expect(main.top.whereType<int>(), isEmpty);
    final side = rows.where(
      (r) => c.graph.style(r.node.id) == NodeStyle.branch,
    );
    expect(side.map((r) => r.lane), everyElement(1));
    expect(forkRow.lane, 0);
    expect(forkRow.merges, [1]);
  });

  test('restore paths cross the common ancestor in execution order', () {
    final c = blank();
    addTearDown(c.dispose);
    final fork = c.graph.head!;
    note(c, 'side 1');
    final side = c.graph.head!;
    note(c, 'side 2');
    final tip = c.graph.head!;
    c.restore(fork);
    note(c, 'main 1');
    final main = c.graph.head!;
    note(c, 'main 2');
    final head = c.graph.head!;
    expect(c.graph.pathTo(tip).undo, [head, main]);
    expect(c.graph.pathTo(tip).apply, [side, tip]);
    expect(c.graph.pathTo(head).undo, isEmpty);
    expect(c.graph.pathTo(head).apply, isEmpty);
    expect(c.graph.pathTo(fork).undo, [head, main]);
    expect(c.graph.pathTo(fork).apply, isEmpty);
    c.restore(fork);
    expect(c.graph.pathTo(head).undo, isEmpty);
    expect(c.graph.pathTo(head).apply, [main, head]);
  });

  test('folding preserves branch roots, nested forks and the active line', () {
    final c = blank();
    addTearDown(c.dispose);
    final fork = c.graph.head!;
    note(c, 'side 1');
    final root = c.graph.head!;
    note(c, 'side 2');
    final tip = c.graph.head!;
    c.restore(root);
    note(c, 'nested fork');
    final nested = c.graph.head!;
    c.restore(fork);
    note(c, 'main');
    final graph = c.graph;
    expect(graph.branches[root], [root, tip, nested]);
    final folded = graph.folded({});
    expect(folded.nodes.containsKey(root), isTrue);
    expect(folded.nodes.containsKey(tip), isFalse);
    expect(folded.nodes.containsKey(nested), isFalse);
    expect(folded.rows.firstWhere((r) => r.node.id == fork).merges, [1]);
    expect(graph.folded({root}).nodes.keys, graph.nodes.keys);
    expect(graph.nodes.length, folded.nodes.length + 2);
  });

  test('changes are described in plain language', () async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post(await c.propose());
    final before = c.event!;
    final g = before.games.first;
    c.recordResult(g.id, Outcome.draw);
    final changes = describeChanges(before, c.event!);
    expect(changes, hasLength(1));
    expect(changes.single, contains('board ${g.board}'));
    expect(changes.single, contains('— → ½–½'));
    expect(describeChanges(before, before.copy(name: 'Sunday Quads')), [
      'Event name: “Saturday Quads” → “Sunday Quads”',
    ]);
  });

  test('restore preview includes ranking and report identity changes', () {
    final c = fixture();
    addTearDown(c.dispose);
    final before = c.event!;
    final after = before.copy(
      useTiebreaks: true,
      endDate: '2099-12-31',
      city: 'Boston',
      state: 'MA',
      zip: '02110',
      level: 'S',
      players: [
        before.players.first.copy(state: 'NY', reportName: 'PLAYER, NEW'),
        ...before.players.skip(1),
      ],
    );
    final changes = describeChanges(before, after).join('\n');
    for (final detail in [
      'Tie-break rankings enabled',
      'End date',
      'Boston',
      'MA',
      '02110',
      'Rating report section type',
      'NY',
      'PLAYER, NEW',
    ]) {
      expect(changes, contains(detail));
    }
  });

  test(
    'restore preview includes pairing assumptions, notes and schedule',
    () async {
      final c = fixture();
      addTearDown(c.dispose);
      c.post(await c.propose());
      final before = c.event!;
      final section = before.sections.first;
      final round = section.rounds.first;
      final after = before.copy(
        sections: [
          section.copy(
            timeControl: 'G/90',
            sideGames: true,
            quadPairings: [
              [0, 1, 2, 3],
              [0, 2, 1, 3],
              [0, 3, 1, 2],
            ],
            players: section.players.reversed.toList(),
            rounds: [
              round.copy(
                games: [
                  round.games.first.copy(
                    pairingAssumption: Outcome.draw,
                    pairingReason: 'Director ruling',
                    note: 'Reviewed',
                  ),
                  ...round.games.skip(1),
                ],
              ),
            ],
          ),
          ...before.sections.skip(1),
        ],
      );
      final changes = describeChanges(before, after).join('\n');
      for (final detail in [
        'G/90',
        'side games',
        'quad pairing schedule',
        'player order',
        'pairing assumption',
        'Director ruling',
        'Reviewed',
      ]) {
        expect(changes, contains(detail));
      }
      final restored = describeChanges(after, before).join('\n');
      expect(restored, contains('note (empty)'));
      expect(restored, contains('pairing assumption'));
    },
  );

  test('the graph and its forward line survive reopening', () {
    final dir = Directory.systemTemp.createTempSync('meow-history-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'e.meow');
    var c = TournamentController(SqliteEventRepository(path));
    c.create('History');
    c.importPlayers([Player(id: 'a', name: 'Ann')]);
    note(c, 'B');
    c.undo();
    final head = c.graph.head, forward = c.graph.forward;
    c.dispose();
    c = TournamentController(SqliteEventRepository(path));
    addTearDown(c.dispose);
    expect(c.graph.head, head);
    expect(c.graph.forward, forward);
    c.redo();
    expect(c.event!.player('a').notes, 'B');
  });

  test('a version 1 file starts its graph from its current state', () {
    final dir = Directory.systemTemp.createTempSync('meow-history-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'old.meow');
    final c = TournamentController(SqliteEventRepository(path));
    c.create('Old');
    c.importPlayers([Player(id: 'a', name: 'Ann')]);
    final expected = c.event!.encode();
    c.dispose();
    // Rebuild the version 1 audit table, which had no graph.
    final db = sqlite3.open(path);
    db.execute('''DROP INDEX audit_node;
CREATE TABLE audit1 (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, action TEXT NOT NULL, timestamp TEXT NOT NULL, before_state TEXT, undone INTEGER NOT NULL DEFAULT 0);
INSERT INTO audit1(revision,action,timestamp) SELECT revision,action,timestamp FROM audit;
DROP TABLE audit; ALTER TABLE audit1 RENAME TO audit; DROP TABLE node;
PRAGMA user_version = 1;''');
    db.close();
    final migrated = TournamentController(SqliteEventRepository(path));
    addTearDown(migrated.dispose);
    expect(migrated.event!.encode(), expected);
    expect(migrated.graph.nodes.values.single.action, 'Earlier changes');
    expect(migrated.canUndo, false);
    note(migrated, 'new');
    migrated.undo();
    expect(migrated.event!.encode(), isNot(expected)); // revision advanced
    expect(migrated.event!.player('a').notes, isEmpty);
    expect(
      migrated.repository.history().map((h) => h['action']),
      containsAll(['Create event', 'Start history graph']),
    );
  });

  group('recovery points', () {
    /// A three-round Swiss of eight, every round played out.
    Future<TournamentController> threeRounds() async {
      final c = TournamentController(SqliteEventRepository(':memory:'));
      c.create('Tuesday Swiss');
      c.importPlayers([
        for (var i = 0; i < 8; i++)
          Player(id: 's$i', name: 'Swiss $i', rating: 1800 - i * 50),
      ]);
      c.addSection('Open', Format.swiss, 3);
      for (var r = 0; r < 3; r++) {
        c.post(await c.propose());
        for (final g in c.event!.sections.single.rounds.last.games) {
          c.recordResult(g.id, Outcome.whiteWin);
        }
      }
      return c;
    }

    test('a reading budget finds the same points over several calls', () async {
      final dir = Directory.systemTemp.createTempSync('meow-history-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'e.meow');
      final first = TournamentController(SqliteEventRepository(path));
      first.create('Tuesday Swiss');
      first.importPlayers([
        for (var i = 0; i < 8; i++)
          Player(id: 's$i', name: 'Swiss $i', rating: 1800 - i * 50),
      ]);
      first.addSection('Open', Format.swiss, 3);
      for (var r = 0; r < 3; r++) {
        first.post(await first.propose());
        for (final g in first.event!.sections.single.rounds.last.games) {
          first.recordResult(g.id, Outcome.whiteWin);
        }
      }
      final expected = [
        for (final x in first.recoveryPoints()) (x.node, x.mark.title),
      ];
      first.dispose();
      // Reopened, nothing is known yet: each call reads a few saved states
      // and carries on from there the next time.
      final c = TournamentController(SqliteEventRepository(path));
      addTearDown(c.dispose);
      var calls = 0;
      ({List<RecoveryPoint> points, bool complete}) found;
      do {
        found = c.recoveryPointsWithin(reads: 3);
        calls++;
      } while (!found.complete && calls < 100);
      expect(found.complete, isTrue);
      expect(calls, greaterThan(3));
      expect([for (final x in found.points) (x.node, x.mark.title)], expected);
    });

    test('a time budget always reads at least one step', () async {
      final dir = Directory.systemTemp.createTempSync('meow-history-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'e.meow');
      final first = TournamentController(SqliteEventRepository(path));
      first.create('Tuesday Swiss');
      first.importPlayers([
        for (var i = 0; i < 8; i++)
          Player(id: 's$i', name: 'Swiss $i', rating: 1800 - i * 50),
      ]);
      first.addSection('Open', Format.swiss, 3);
      for (var r = 0; r < 3; r++) {
        first.post(await first.propose());
        for (final g in first.event!.sections.single.rounds.last.games) {
          first.recordResult(g.id, Outcome.whiteWin);
        }
      }
      final expected = [
        for (final x in first.recoveryPoints()) (x.node, x.mark.title),
      ];
      first.dispose();
      // A zero budget still reads one step per call, so it finishes.
      final fresh = TournamentController(SqliteEventRepository(path));
      addTearDown(fresh.dispose);
      var calls = 0;
      ({List<RecoveryPoint> points, bool complete}) found;
      do {
        found = fresh.recoveryPointsWithin(within: Duration.zero);
        calls++;
      } while (!found.complete && calls < 1000);
      expect(found.complete, isTrue);
      expect(calls, greaterThan(1));
      expect([for (final x in found.points) (x.node, x.mark.title)], expected);
    });

    test('a step saved now costs no reading to find later', () async {
      final c = blank();
      addTearDown(c.dispose);
      c.addSection('Open', Format.swiss, 3);
      c.importPlayers([
        for (var i = 0; i < 6; i++) Player(id: 'n$i', name: 'New $i'),
      ]);
      // The workspace reads the history after every save.
      c.graph;
      final found = c.recoveryPointsWithin(limit: 1, reads: 0);
      expect(found.complete, isTrue);
      expect(found.points.single.mark.title, 'Before importing 6 players');
    });

    test('name every pairing and the import, newest first', () async {
      final c = await threeRounds();
      addTearDown(c.dispose);
      final points = c.recoveryPoints();
      expect(points.map((p) => p.mark.title), [
        'Before round 3 pairings',
        'Before round 2 pairings',
        'Before round 1 pairings',
        'Before importing 8 players',
      ]);
      expect(points.first.mark.detail, 'Open');
      // A limited walk stops early and agrees with the full one.
      expect(
        c.recoveryPoints(limit: 2).map((p) => p.node),
        points.take(2).map((p) => p.node),
      );
    });

    test('going to one lands just before that round was paired', () async {
      final c = await threeRounds();
      addTearDown(c.dispose);
      final point = c.recoveryPoints().first;
      expect(c.lossesTo(point.node), isNotEmpty);
      c.restore(point.node, acceptLosses: true);
      final open = c.event!.sections.single;
      expect(open.rounds, hasLength(2));
      expect(open.rounds.every((r) => r.complete), isTrue);
      // The round paired and played afterwards is still the newest version.
      expect(c.latestNode, isNot(c.graph.head));
      c.restore(c.latestNode!);
      expect(c.event!.sections.single.rounds, hasLength(3));
      expect(c.latestNode, c.graph.head);
    });

    test('the last move is reported until the next change', () async {
      final c = await threeRounds();
      addTearDown(c.dispose);
      final head = c.graph.head!;
      c.undo();
      expect(c.lastMove?.verb, 'Undid');
      expect(c.lastMove?.from, head);
      expect(c.lastMove?.to, c.graph.head);
      c.redo();
      expect(c.lastMove?.verb, 'Redid');
      c.restore(c.recoveryPoints().first.node, acceptLosses: true);
      expect(c.lastMove?.verb, 'Went to');
      c.savePlayer(c.event!.players.first.copy(club: 'Boylston'));
      expect(c.lastMove, isNull);
    });

    test('the save time is the newest save, not the version shown', () async {
      final c = await threeRounds();
      addTearDown(c.dispose);
      final first = c.graph.nodes[c.recoveryPoints().last.node]!.timestamp;
      c.restore(c.recoveryPoints().last.node, acceptLosses: true);
      // Going back is saved now; the version it went to is older.
      expect(
        c.repository.lastSaved()!.compareTo(first),
        greaterThanOrEqualTo(0),
      );
      expect(
        c.repository.lastSaved(),
        c.repository.history().first['timestamp'],
      );
    });

    test(
      'marks are the same whether read from the controller or computed',
      () async {
        final c = await threeRounds();
        addTearDown(c.dispose);
        for (final p in c.recoveryPoints()) {
          final marks = recoveryMarks(
            c.repository.snapshot(p.node),
            c.repository.snapshot(p.step),
          );
          expect(marks.map((m) => m.title), contains(p.mark.title));
        }
      },
    );
  });
}
