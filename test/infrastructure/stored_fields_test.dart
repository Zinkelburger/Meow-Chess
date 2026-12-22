import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/prizes.dart';
import 'package:meow_chess/domain/section_settings.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

/// Every key an event file stores, by class, under the file format version
/// that first had it. An older build that opens a newer file drops the keys
/// it does not know, so a new key belongs under a new version: raise
/// `SqliteEventRepository.schemaVersion` and add it here
/// (docs/ARCHITECTURE.md, "File format version").
///
/// Version 2 is every release up to 1.4.0, which did not raise the version
/// for the fields they added; version 3 (1.5) stored nothing new.
const _keys = <String, Map<int, String>>{
  'Event': {
    2:
        'id name date timeControl venue tdId assistantTdId otherTdIds '
        'affiliateId revision practice backupFolder lastBackupRevision '
        'players sections transitions notes submission rosterSource policy '
        'endDate city state zip level useTiebreaks colorToss tiebreaks online '
        'rulings fide fideTiebreaks',
    4: 'playUpLimit',
  },
  'Player': {
    2:
        'id personId name memberId rating checkedIn withdrawn club team avoid '
        'notes registrationNote source house byes state reportName '
        'ratingEvidence membershipEvidence pairingRating prizeRating '
        'ratingNote foreignRating foreignFederation fixedBoard reentryOf '
        'irrevocableByes computer fideId fideStandard fideRapid fideBlitz '
        'title federation birthDate sex fideEvidence',
    4: 'noteHandled',
  },
  'Section': {
    2:
        'id name players format plannedRounds boardStart doubleGames rounds '
        'ratingCeiling ratingFloor rangeExceptions timeControl sideGames '
        'quadPairings accelerated avoidTeammates variations byeRules prizes '
        'rrTable doubleCycle homeTeam holland bracket partners unrated '
        'fideRated fideRanking fideOrder pabPoints bakuLast',
    4: 'roundsUnset',
  },
  'Round': {
    2:
        'number games byes postedAt startedAt revision policy note '
        'explanations',
  },
  'Game': {
    2:
        'id white black board leg outcome note pairingAssumption '
        'pairingReason adjudicated prizeOutcome whitePartner blackPartner '
        'shortGame',
  },
  'ByeAward': {2: 'player points reason allocated'},
  'FideRegistration': {2: 'federation chiefArbiter chiefArbiterId deputies'},
  'FideOfficial': {2: 'name id'},
  'ByePolicy': {
    2: 'lastHalfByeRound maxHalfByes deadlineMinutes irrevocableFromRound',
  },
  'PrizeTable': {
    2: 'basedOn fundCents withdrawnEligible unratedCapCents list teams',
  },
  'Prize': {
    2:
        'id label kind place min max points cents trophy item guaranteed '
        'eligible',
  },
  'TeamAwards': {2: 'counting method minPlayers'},
  'Holland': {2: 'group role qualifiers unbalanced'},
  // A bracket is stored as read; its keys are `gamesPerMatch`, `tiebreak`,
  // `seeds` and `rounds`.
  'Bracket': {2: ''},
  'BracketRound': {2: 'stage name rounds decisions'},
  'BracketDecision': {2: 'board advanced reason'},
  // Inside `ratingEvidence`, which every release keeps whole.
  'MemberObservation': {
    2:
        'id name reportName state status expiration provider retrievedAt '
        'supplementDate ratings fideId fideCountry fideTitle gender',
  },
};

/// Classes with a `toJson` that is not part of an event file: reports, or a
/// preference, which an older build leaves alone.
const _notStored = {
  'Announcement', // inside rosterSource, which every release keeps whole
  'PlayerAward',
  'PrizeAllocation',
  'PrizeLine',
  'TeamPrizeAllocation',
  'TeamPrizeLine',
  'TeamStanding',
  'ScoreboardSettings',
  'ScoreboardTable',
};

/// The stored values of each enum, by version, as for [_keys]. An older
/// build refuses or misreads a value it does not know.
final _values = <String, (Iterable<String>, Map<int, String>)>{
  'Format': (
    Format.values.map((v) => v.name),
    {2: 'quad swiss roundRobin scheveningen knockout ladder bughouse'},
  ),
  'Outcome': (
    Outcome.values.map((v) => v.name),
    {
      2:
          'unreported whiteWin draw blackWin whiteForfeit blackForfeit '
          'doubleForfeit unfinished disputed whiteHalf blackHalf bothLose',
    },
  ),
  'Acceleration': (
    Acceleration.values.map((v) => v.code),
    {2: 'addedScore adjustedRating sixths baku'},
  ),
  'ColorToss': (
    ColorToss.values.map((v) => v.code),
    {2: 'higherWhite higherBlack'},
  ),
  'Variation': (
    Variation.values.map((v) => v.code),
    {2: '29E4a 29E4b 29E4d 29E5h 28L2a 29I 29I2 29J 28S5latest'},
  ),
  'HollandRole': (HollandRole.values.map((v) => v.code), {2: 'prelim final'}),
  'KnockoutTiebreak': (
    KnockoutTiebreak.values.map((v) => v.code),
    {2: 'none rapid blitz armageddon'},
  ),
  'PrizeKind': (
    PrizeKind.values.map((v) => v.code),
    {2: 'place class under unrated junior senior points computer team'},
  ),
};

const _decide =
    'The file format changed. Raise SqliteEventRepository.schemaVersion and '
    'list the change under the new version here, so that older releases '
    'refuse the file instead of dropping what they do not know.';

Set<String> _words(Iterable<String> lists) => {
  for (final list in lists) ...list.split(' ').where((w) => w.isNotEmpty),
};

/// The keys each class in lib/domain writes in its `toJson`, read from the
/// source: a key written only when set would be missed by encoding a sample.
Map<String, Set<String>> _written() {
  final out = <String, Set<String>>{};
  final classes = RegExp(
    r'^(?:abstract |final |sealed |base )*class (\w+)',
    multiLine: true,
  );
  final keys = RegExp(r"'(\w+)'\s*:");
  for (final file
      in Directory('lib/domain').listSync().whereType<File>().where(
        (f) => f.path.endsWith('.dart'),
      )) {
    final source = file.readAsStringSync();
    for (final m in RegExp(
      r'(?:Json|Map<String, \w+\??>) toJson\(\)\s*(=>|\{)',
    ).allMatches(source)) {
      final name = classes
          .allMatches(source.substring(0, m.start))
          .last
          .group(1)!;
      // To the end of the member: the line that closes it at its indent.
      final end = RegExp(
        r';\n(?=\n|  [\w/@}]|\})',
      ).firstMatch(source.substring(m.end));
      final body = source.substring(m.end, m.end + end!.start);
      (out[name] ??= {}).addAll(keys.allMatches(body).map((k) => k.group(1)!));
    }
  }
  return out;
}

void main() {
  test('every stored key is listed under the version that added it', () {
    final written = _written();
    expect(
      written.keys.toSet().difference(_notStored),
      _keys.keys.toSet(),
      reason: 'A class in lib/domain gained or lost a toJson. $_decide',
    );
    for (final MapEntry(key: name, value: versions) in _keys.entries) {
      expect(written[name], _words(versions.values), reason: '$name: $_decide');
    }
  });

  test('every stored enum value is listed under the version that added it', () {
    for (final MapEntry(key: name, value: (values, versions))
        in _values.entries) {
      expect(
        values.where((v) => v.isNotEmpty).toSet(),
        _words(versions.values),
        reason: '$name: $_decide',
      );
    }
  });

  test('the file format version is the newest one listed', () {
    final newest = [
      for (final versions in _keys.values) ...versions.keys,
      for (final (_, versions) in _values.values) ...versions.keys,
    ].reduce((a, b) => a > b ? a : b);
    // Lower only when the version was raised for a change to the tables.
    expect(
      SqliteEventRepository.schemaVersion,
      greaterThanOrEqualTo(newest),
      reason: _decide,
    );
  });
}
