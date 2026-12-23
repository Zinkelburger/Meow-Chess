// A new section can take players out of a round nobody has started, as Move
// and Combine do; and a taken US Chess ID says where its holder plays.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'unpair_move_test.dart' show refuses;

void main() {
  Future<TournamentController> paired() async {
    final c = fixture(count: 8, format: Format.swiss);
    addTearDown(c.dispose);
    c.post(await c.propose());
    return c;
  }

  test('players leave a round not started, in one step', () async {
    final c = await paired();
    final [a, b] = c.event!.sections;
    final two = a.players.take(2).toList(), revision = c.event!.revision;
    c.createSections(two, format: Format.swiss, name: 'Top', unpair: true);
    expect(c.event!.revision, revision + 1);
    expect(c.event!.sections.map((s) => s.name), [a.name, b.name, 'Top']);
    expect(c.event!.sections.map((s) => s.rounds.length), [0, 1, 0]);
    expect(c.event!.sections.last.players, two);
    c.undo();
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
    expect(c.event!.sections.first.players, a.players);
  });

  test('never out of a round with a result, nor without being asked', () async {
    final c = await paired();
    final a = c.event!.sections.first;
    void create({required bool unpair}) => c.createSections(
      a.players.take(2).toList(),
      format: Format.swiss,
      name: 'Top',
      unpair: unpair,
    );
    expect(() => create(unpair: false), refuses(['has been paired']));
    c.recordResult(a.rounds.single.games.first.id, Outcome.draw);
    final revision = c.event!.revision;
    expect(() => create(unpair: true), refuses([a.name, 'has started']));
    expect(c.event!.revision, revision);
  });

  test('a taken ID says which section its holder is in', () {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final holder = c.event!.players.first;
    expect(
      () => c.savePlayer(
        Player(id: 'new', name: 'Late Kid', memberId: holder.memberId),
      ),
      refuses([holder.name, 'already in ${c.event!.sections.single.name}']),
    );
  });

  test('history counts one player, one board and one bye', () {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    final before = c.event!, s = before.sections.single;
    final now = before.copy(
      sections: [
        s.copy(
          players: s.players.take(3).toList(),
          rounds: [
            Round(
              number: 1,
              games: [
                Game(
                  id: 'g',
                  board: 1,
                  white: s.players[0],
                  black: s.players[1],
                ),
              ],
              byes: [ByeAward(s.players[2], 2, 'Bye')],
            ),
          ],
        ),
        Section(id: 'solo', name: 'Solo', players: [s.players[3]]),
      ],
    );
    final said = describeChanges(before, now).join('\n');
    expect(said, contains('Created section Solo with 1 player'));
    expect(said, contains('round 1 paired (1 board, 1 bye)'));
  });
}
