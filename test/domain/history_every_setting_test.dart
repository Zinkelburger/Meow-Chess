import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';

/// Every stored value of every record, changed one at a time while another
/// value of the same record changes too. History once noticed a value it had
/// no words for only when nothing else had changed.
Event base() => Event(
  id: 'e',
  name: 'Open',
  date: '2026-10-03',
  players: [
    Player(id: 'a', name: 'Ann', rating: 1500, registrationNote: 'Paid'),
    Player(id: 'b', name: 'Bob', rating: 1400),
    Player(id: 'c', name: 'Cal', rating: 1300),
  ],
  sections: [
    Section(
      id: 's',
      name: 'Main',
      players: const ['a', 'b', 'c'],
      plannedRounds: 4,
      rounds: [
        Round(
          number: 1,
          games: const [
            Game(
              id: 'g',
              white: 'a',
              black: 'b',
              board: 1,
              outcome: Outcome.whiteWin,
            ),
          ],
          byes: const [ByeAward('c', 2, 'Pairing bye', allocated: true)],
          postedAt: '2026-10-03T14:00:00Z',
        ),
      ],
    ),
  ],
);

Json _record(Json event, String kind) {
  final section = (event['sections'] as List).single as Json;
  final round = (section['rounds'] as List).single as Json;
  return switch (kind) {
    'event' => event,
    'player' => (event['players'] as List).first as Json,
    'section' => section,
    'round' => round,
    _ => (round['games'] as List).single as Json,
  };
}

/// A new value for each stored key, and the key changed alongside.
const _changes = <String, (String, Map<String, Object?>)>{
  'event': (
    'city',
    {
      'name': 'Closed',
      'date': '2026-10-02',
      'endDate': '2026-10-05',
      'timeControl': 'G/61 d5',
      'venue': 'Hall',
      'tdId': '12345678',
      'assistantTdId': '12345679',
      'otherTdIds': '12345670',
      'affiliateId': 'A6012345',
      'practice': true,
      'notes': 'Bring clocks',
      'submission': 'Sent',
      'rosterSource': {'file': 'club.csv'},
      'policy': 'other',
      'state': 'MA',
      'zip': '02110',
      'level': 'S',
      'useTiebreaks': true,
      'colorToss': 'higherWhite',
      'tiebreaks': ['solkoff'],
      'online': true,
      'rulings': [
        {'id': 'r', 'at': '2026-10-03T15:00:00Z', 'text': 'Noted'},
      ],
      'fide': {'federation': 'CAN'},
      'fideTiebreaks': ['BH'],
      'playUpLimit': 200,
    },
  ),
  'player': (
    'club',
    {
      'name': 'Anna',
      'memberId': '12345678',
      'rating': 1510,
      'checkedIn': true,
      'withdrawn': true,
      'team': 'Lions',
      'avoid': ['b'],
      'notes': 'Late',
      'registrationNote': 'Refund',
      'noteHandled': 'Paid',
      'source': 'club.csv',
      'house': true,
      'byes': {'3': 1},
      'state': 'MA',
      'reportName': 'DOE, ANN',
      'ratingEvidence': {'month': '2026-10'},
      'membershipEvidence': {'expires': '2027-01-31'},
      'pairingRating': 1600,
      'prizeRating': 1600,
      'ratingNote': 'Estimated',
      'foreignRating': 1700,
      'foreignFederation': 'CAN',
      'fixedBoard': 5,
      'reentryOf': 'c',
      'irrevocableByes': [3],
      'computer': true,
      'fideId': '2000001',
      'fideStandard': 1700,
      'fideRapid': 1700,
      'fideBlitz': 1700,
      'title': 'WFM',
      'federation': 'CAN',
      'birthDate': '2000-01-01',
      'sex': 'w',
      'fideEvidence': {'month': '2026-10'},
    },
  ),
  'section': (
    'name',
    {
      'players': ['b', 'a', 'c'],
      'format': 'roundRobin',
      'plannedRounds': 5,
      'boardStart': 9,
      'doubleGames': true,
      'ratingCeiling': 2000,
      'ratingFloor': 800,
      'rangeExceptions': {'a': 'Asked'},
      'timeControl': 'G/61 d5',
      'sideGames': true,
      'quadPairings': [
        [0, 1, 2, 3],
      ],
      'accelerated': 'addedScore',
      'avoidTeammates': true,
      'variations': ['29E4a'],
      'byeRules': {'maxHalfByes': 2},
      'prizes': {
        'list': [
          {'id': 'p', 'kind': 'place', 'place': 1, 'cents': 100},
        ],
      },
      'rrTable': 'crenshaw',
      'doubleCycle': true,
      'homeTeam': 'Lions',
      'holland': {'group': 'h', 'role': 'prelim', 'qualifiers': 2},
      'bracket': {'gamesPerMatch': 2},
      'partners': [
        ['a', 'b'],
      ],
      'unrated': true,
      'fideRated': true,
      'fideRanking': 'FIDE',
      'pabPoints': 1,
      'roundsUnset': true,
      'startDate': '2026-10-02',
      'endDate': '2026-10-05',
    },
  ),
  'round': (
    'note',
    {
      'postedAt': '2026-10-03T14:05:00Z',
      'startedAt': '2026-10-03T14:10:00Z',
      'policy': 'other-policy',
    },
  ),
  'game': (
    'note',
    {
      'board': 7,
      'outcome': 'draw',
      'pairingAssumption': 'draw',
      'pairingReason': 'Still playing',
      'adjudicated': true,
      'prizeOutcome': 'draw',
      'whitePartner': 'c',
      'blackPartner': 'c',
      'shortGame': true,
    },
  ),
};

void main() {
  Event parse(Json j) => Event.fromJson(jsonDecode(jsonEncode(j)) as Json);

  for (final MapEntry(key: kind, value: (beside, values)) in _changes.entries) {
    test('no stored value of a $kind changes unsaid beside another', () {
      // As a file holds it, with the defaults written out.
      final before = parse(base().toJson());
      Json fresh() => jsonDecode(jsonEncode(before.toJson())) as Json;
      final other = fresh();
      _record(other, kind)[beside] = 'Something else';
      final alone = describeChanges(before, parse(other));
      expect(alone, isNotEmpty);
      for (final MapEntry(:key, :value) in values.entries) {
        final both = fresh();
        final record = _record(both, kind);
        record[beside] = 'Something else';
        expect(jsonEncode(record[key]), isNot(jsonEncode(value)), reason: key);
        record[key] = value;
        final after = parse(both);
        // The value survives the file, so it is a real difference.
        expect(
          jsonEncode(_record(after.toJson(), kind)[key]),
          isNot(jsonEncode(_record(fresh(), kind)[key])),
          reason: key,
        );
        final told = describeChanges(before, after);
        expect(told, isNot(alone), reason: '$kind $key');
        // And back again, as undoing it reads.
        expect(
          describeChanges(after, before),
          isNot(describeChanges(parse(other), before)),
          reason: '$kind $key taken back',
        );
      }
    });
  }

  test('pairing round 1 is not also told as a new player order', () {
    final paired = base();
    final s = paired.sections.single;
    final before = paired.copy(
      sections: [
        s.copy(players: const ['c', 'b', 'a'], rounds: const []),
      ],
    );
    expect(
      describeChanges(before, paired).where((l) => l.contains('order')),
      isEmpty,
    );
    // Reordering on its own still is.
    final moved = paired.copy(
      sections: [
        s.copy(players: const ['c', 'b', 'a']),
      ],
    );
    expect(
      describeChanges(paired, moved).where((l) => l.contains('order')),
      isNotEmpty,
    );
  });
}
