import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/infrastructure/roster_import.dart';

void main() {
  test('only plain round numbers are read as byes', () {
    for (final (text, rounds) in [
      ('R3', [3]),
      ('Rd. 3', [3]),
      ('round 1', [1]),
      ('3, 5', [3, 5]),
      ('R1 & R4', [1, 4]),
      ('rounds 1 and 2', [1, 2]),
      ('', <int>[]),
      ('none', <int>[]),
      ('3', null),
      ('5, 3', null),
      ('leaving after round 3', null),
      ('R40', null),
    ]) {
      expect(parseByeRounds(text), rounds, reason: text);
    }
  });

  test(
    'a Byes column gives half-point byes, or a note that says what it is',
    () {
      final rows = parseRoster(
        'Name,Rating,Byes,Notes\n'
        'Ann Lee,1500,R3,\n'
        'Bo Diaz,1400,3,\n'
        'Cy Park,1300,,Needs a ramp\n'
        'Di Voss,1200,"2, 4",Late\n',
      );
      final [ann, bo, cy, di] = [for (final r in rows) r.player!];
      expect(ann.byes, {3: 1});
      expect(ann.noteWaiting, isFalse);
      // Round 3 or three byes: the director decides, told what the 3 is.
      expect(bo.byes, isEmpty);
      expect(bo.registrationNote, 'Byes: 3');
      expect(bo.noteWaiting, isTrue);
      expect(cy.registrationNote, 'Needs a ramp');
      expect(di.byes, {2: 1, 4: 1});
      expect(di.registrationNote, contains('Late'));
      expect(di.noteWaiting, isTrue);
    },
  );

  test('a lone number under Bye rounds is a round', () {
    for (final (heading, byes, note) in [
      ('Bye rounds', {1: 1}, 'Byes: 1'),
      ('Bye round(s)', {1: 1}, 'Byes: 1'),
      ('Byes', <int, int>{}, 'Byes: 1'),
      ('Requested byes', <int, int>{}, 'Byes: 1'),
    ]) {
      final ann = parseRoster(
        'Name,Rating,$heading\nAnn Lee,1500,1\n',
      ).single.player!;
      expect(ann.byes, byes, reason: heading);
      expect(ann.registrationNote, note, reason: heading);
      expect(ann.noteWaiting, byes.isEmpty, reason: heading);
    }
  });
}
