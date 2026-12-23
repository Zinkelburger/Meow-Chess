// A quad's games are known before any of them is typed, so a rating report
// is not ready while a whole quad has no results.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';

import '../dbf_reader.dart' show readDbf;
import '../support.dart';

const waiting = 'Complete all scheduled rounds and results.';

/// Two quads ready to report but for their results.
TournamentController quads() {
  final c = fixture();
  c.change(
    'Fill in the report',
    c.event!.copy(
      date: '2026-12-01',
      tdId: '12345678',
      affiliateId: 'A6012345',
      city: 'Boston',
      state: 'MA',
      zip: '02116',
      timeControl: 'G/60;d5',
      players: [
        for (final (i, p) in c.event!.players.indexed)
          p.copy(name: 'Given$i Family$i', state: 'MA'),
      ],
    ),
  );
  return c;
}

void play(TournamentController c, Section s, [int rounds = 3]) {
  for (final r in s.rounds.take(rounds).toList()) {
    for (final g in r.games) {
      if (!g.outcome.resolved) c.recordResult(g.id, Outcome.whiteWin);
    }
  }
}

void main() {
  final today = DateTime(2026, 12, 2);
  List<String> blocking(TournamentController c) =>
      ratingPreflight(c.event!, today: today);
  List<String> advice(TournamentController c) => [
    for (final i in ratingIssues(c.event!, today: today))
      if (!i.blocking) i.message,
  ];

  test('a quad with nothing typed holds the report back', () {
    final c = quads();
    addTearDown(c.dispose);
    final [first, second] = c.pairingEvent.sections;
    play(c, first);
    expect(c.event!.sections.last.rounds, isEmpty);
    expect(blocking(c), [waiting]);
    expect(advice(c).where((m) => m.contains('left out')), isEmpty);
    final issue = ratingIssues(
      c.event!,
      today: today,
    ).singleWhere((i) => i.message == waiting);
    expect([for (final r in issue.repairs) r.id], [second.id]);
    expect(
      () => ratingPackage(c.event!, today: today),
      throwsA(isA<TournamentException>()),
    );

    play(c, c.pairingEvent.sections.last, 2);
    expect(blocking(c), [waiting]);
    play(c, c.pairingEvent.sections.last);
    expect(blocking(c), isEmpty);
    expect(ratingManifest(c.event!, const {})['sections'], hasLength(2));
  });

  test('a quad everybody left, or down to one player, does not', () {
    for (final left in [4, 3]) {
      final c = quads();
      addTearDown(c.dispose);
      play(c, c.pairingEvent.sections.first);
      final second = c.event!.sections.last;
      c.setWithdrawn(second.players.take(left), true);
      expect(blocking(c), isEmpty, reason: '$left left');
      expect(advice(c), contains(contains('${second.name} has no played')));
      expect(ratingManifest(c.event!, const {})['sections'], hasLength(1));
    }
  });

  test('nor does one that nobody may pair, once everybody left it', () {
    final c = quads();
    addTearDown(c.dispose);
    play(c, c.pairingEvent.sections.first);
    final second = c.event!.sections.last;
    c.avoidPair(second.players[0], second.players[1], true);
    // Its schedule cannot be played as it stands: that is not "no games".
    expect(blocking(c), [waiting]);
    c.setWithdrawn(second.players, true);
    expect(blocking(c), isEmpty);
  });

  test('forfeits recorded by hand settle a quad', () {
    final c = quads();
    addTearDown(c.dispose);
    final [first, second] = c.pairingEvent.sections;
    play(c, first);
    for (final r in second.rounds) {
      for (final g in r.games) {
        c.recordResult(g.id, Outcome.doubleForfeit);
      }
    }
    expect(blocking(c), isEmpty);
    expect(advice(c), contains(contains('has no played games')));
  });

  test('a quad broken off after round 1 is reported with its forfeits', () {
    final c = quads();
    addTearDown(c.dispose);
    final [first, second] = c.pairingEvent.sections;
    play(c, first);
    play(c, second, 1);
    c.setWithdrawn(second.players.take(3), true);
    // Rounds 2 and 3 have nothing left to type.
    expect(blocking(c), isEmpty);
    final files = ratingPackage(c.event!, today: today);
    final sections = readDbf(files['TSEXPORT.DBF']!).$2;
    expect(sections, hasLength(2));
    expect(
      (ratingManifest(c.event!, files)['sections'] as List).map(
        (s) => (s as Map)['reportedRounds'],
      ),
      [3, 3],
    );
  });
}
