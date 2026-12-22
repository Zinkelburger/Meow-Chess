// One person entered twice and noticed after pairing: Check event asks about
// it, and the spare entry can be set aside so the rating report leaves it out.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/event_check.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/name_match.dart';
import 'package:meow_chess/domain/standings.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';

import 'late_entry_test.dart' show open, post, swiss;

void main() {
  test('names one typo or nickname apart are close; others are not', () {
    for (final (a, b, same) in [
      ('Jonathan Pellworth', 'Jon Pelworth', true),
      ('Pellworth, Jonathan', 'Jonathan Pellworth', true),
      ('José Núñez', 'Jose Nunez', true),
      ('Ann Lee', 'Bob Lee', false),
      ('Player 1', 'Player 2', false),
      ('Smith', 'John Smith', false),
      ('Maria Garcia', 'Mario Lopez', false),
    ]) {
      expect(nearlySameName(a, b), same, reason: '$a / $b');
    }
  });

  List<CheckFinding> twice(Event e) => checkEvent(
    e,
  ).checks.firstWhere((x) => x.title.contains('entered twice')).findings;

  test('a near-identical name with the same rating is asked about', () {
    final c = swiss();
    addTearDown(c.dispose);
    expect(twice(c.event!), isEmpty);
    Event renamed(String one, String two, int rating) => c.event!.copy(
      players: [
        for (final p in c.event!.players)
          p.id == 'p1'
              ? p.copy(name: one, rating: 1322)
              : p.id == 'p4'
              ? p.copy(name: two, rating: rating)
              : p,
      ],
    );
    final found = twice(renamed('Jonathan Pellworth', 'Jon Pelworth', 1322));
    expect(found.single.players.toSet(), {'p1', 'p4'});
    expect(twice(renamed('Jonathan Pellworth', 'Jon Pelworth', 1400)), isEmpty);
    expect(twice(renamed('Jonathan Pellworth', 'Ann Lee', 1322)), isEmpty);
  });

  test('a spare entry that only forfeited is left out of the report', () async {
    final c = swiss(rounds: 2);
    addTearDown(c.dispose);
    await post(c);
    final first = open(c).rounds.single.games;
    final spareGame = first.first, spare = spareGame.black;
    final real = first.last.white;
    // Still on a board, or with a game played, it is not a spare entry.
    expect(
      () => c.markDuplicate(spare, real),
      throwsA(isA<TournamentException>()),
    );
    c.recordResult(spareGame.id, Outcome.whiteForfeit);
    for (final g in first.skip(1)) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
    expect(
      () => c.markDuplicate(real, spare),
      throwsA(isA<TournamentException>()),
    );
    final revision = c.event!.revision;
    c.markDuplicate(spare, real);
    expect(c.event!.revision, revision + 1);
    expect(c.event!.player(spare).withdrawn, isTrue);
    expect(twice(c.event!), isEmpty);
    await post(c);
    for (final g in open(c).rounds.last.games) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
    // The forfeit win it gave still counts.
    final row = standings(
      c.event!,
      open(c),
    ).firstWhere((r) => r.player.id == spareGame.white);
    expect(row.points, greaterThanOrEqualTo(2));
    expect(ratingIssues(c.event!).where((i) => i.blocking), isEmpty);
    final issue = ratingIssues(
      c.event!,
    ).firstWhere((i) => i.message.contains('left out of the report'));
    expect(issue.message, contains(c.event!.player(spare).name));
  });

  test('before pairing the spare entry is simply removed', () {
    final c = swiss();
    addTearDown(c.dispose);
    c.markDuplicate('p5', 'p1');
    expect(c.event!.players.map((p) => p.id), isNot(contains('p5')));
  });
}
