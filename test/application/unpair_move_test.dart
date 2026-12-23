// A round paired and not started can be taken back, on its own or together
// with a move between sections. A round with a result in it never is.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/section_placement.dart';

import '../support.dart';

Matcher refuses(List<String> parts) => throwsA(
  isA<TournamentException>().having(
    (e) => e.message,
    'message',
    allOf([for (final part in parts) contains(part)]),
  ),
);

void main() {
  /// Two four-player Swiss sections, Quad 1 and Quad 2.
  TournamentController two() {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    return c;
  }

  Future<void> pair(TournamentController c, String id) async =>
      c.post(await c.propose(sectionId: id));

  void finish(TournamentController c, String id) {
    for (final g
        in c.event!.sections.firstWhere((s) => s.id == id).rounds.last.games) {
      c.recordResult(g.id, Outcome.draw);
    }
  }

  test('a move names every section whose pairings hold it up', () async {
    final c = two();
    final [a, b] = c.event!.sections;
    await pair(c, a.id);
    await pair(c, b.id);
    expect(
      () => c.movePlayers([a.players.first], b.id, reason: 'Stronger'),
      refuses(['${a.name} round 1', '${b.name} round 1']),
    );
  });

  test('a move can unpair both sections in the same step', () async {
    final c = two();
    final [a, b] = c.event!.sections;
    await pair(c, a.id);
    await pair(c, b.id);
    final mover = a.players.first, revision = c.event!.revision;
    c.movePlayers([mover], b.id, unpair: true);
    expect(c.event!.sectionOf(mover)!.id, b.id);
    expect(c.event!.sections.map((s) => s.rounds.length), [0, 0]);
    expect(c.event!.revision, revision + 1);
    c.undo();
    expect(c.event!.sectionOf(mover)!.id, a.id);
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
  });

  test('a round with a result is never unpaired by a move', () async {
    final c = two();
    final [a, b] = c.event!.sections;
    await pair(c, a.id);
    await pair(c, b.id);
    c.recordResult(
      c.event!.sections.first.rounds.single.games.first.id,
      Outcome.whiteWin,
    );
    final revision = c.event!.revision;
    expect(
      () => c.movePlayers([a.players.first], b.id, reason: 'x', unpair: true),
      refuses(['${a.name} round 1']),
    );
    expect(c.event!.revision, revision);
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
  });

  test('unequal rounds are known before the move', () async {
    final c = two();
    final [a, b] = c.event!.sections;
    await pair(c, a.id);
    // Only paired, it can be unpaired and is no difference.
    expect(MoveCheck(c.event!, [a.players.first], b.id).problem, isNull);
    finish(c, a.id);
    final problem = MoveCheck(c.event!, [a.players.first], b.id).problem;
    expect(problem, contains('(${a.name} 1, ${b.name} 0)'));
    expect(
      () => c.movePlayers([a.players.first], b.id, reason: 'x', unpair: true),
      refuses([problem!]),
    );
  });

  test('played rounds stay when the next one is unpaired by a move', () async {
    final c = two();
    final [a, b] = c.event!.sections;
    for (final s in [a, b]) {
      await pair(c, s.id);
      finish(c, s.id);
    }
    await pair(c, a.id);
    final check = MoveCheck(c.event!, [a.players.first], b.id);
    expect(check.problem, isNull);
    expect(check.unstarted.map((s) => s.id), [a.id]);
    expect(check.needsReason, isTrue);
    c.movePlayers([a.players.first], b.id, reason: 'Stronger', unpair: true);
    expect(c.event!.sectionOf(a.players.first)!.id, b.id);
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
  });

  test(
    'unpairing takes back the latest round only, before it starts',
    () async {
      final c = two();
      final a = c.event!.sections.first;
      c.reserveBye(a.players.last, 1, 1);
      await pair(c, a.id);
      expect(c.event!.sections.first.rounds, hasLength(1));
      c.unpairRound(a.id);
      expect(c.event!.sections.first.rounds, isEmpty);
      // The bye was asked for, not made by the pairing.
      expect(c.event!.player(a.players.last).byes, {1: 1});
      c.undo();
      expect(c.event!.sections.first.rounds, hasLength(1));
      c.recordResult(
        c.event!.sections.first.rounds.single.games.first.id,
        Outcome.draw,
      );
      expect(() => c.unpairRound(a.id), refuses([a.name]));
      expect(c.event!.sections.first.rounds, hasLength(1));
      expect(
        () => c.unpairRound(c.event!.sections.last.id),
        refuses(['no round']),
      );
    },
  );
}
