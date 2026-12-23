import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/prizes.dart';

List<int> split(
  int dollars,
  List<int> shares, {
  List<int> under = const [],
  int underDollars = 0,
  int round = 5,
}) {
  var n = 0;
  return [
    for (final p in splitFund(
      fundCents: dollars * 100,
      split: shares,
      under: under,
      underCents: underDollars * 100,
      roundCents: round * 100,
      newId: () => '${n++}',
    ))
      p.cents ~/ 100,
  ];
}

Matcher refuses(String words) => throwsA(
  isA<TournamentException>().having(
    (e) => e.message,
    'message',
    contains(words),
  ),
);

void main() {
  test('every split adds up to the fund, highest place first', () {
    for (final shares in [
      [100],
      [60, 40],
      [50, 30, 20],
      [40, 30, 20, 10],
      [35, 25, 15, 15, 10],
    ]) {
      for (var fund = 300; fund <= 3000; fund += 7) {
        for (final round in [1, 5, 10]) {
          final prizes = split(fund, shares, round: round);
          expect(prizes.fold(0, (a, b) => a + b), fund);
          expect(prizes, [...prizes]..sort((a, b) => b.compareTo(a)));
        }
      }
    }
  });

  test('class prizes come out of the fund first', () {
    expect(split(600, [50, 30, 20], under: [1400, 1800], underDollars: 50), [
      250,
      150,
      100,
      50,
      50,
    ]);
  });

  test('terms that cannot be met are refused in words', () {
    expect(() => split(0, [100]), refuses('Enter the cash'));
    expect(() => split(100, []), refuses('percentage'));
    expect(() => split(100, [50, 30]), refuses('80%'));
    expect(() => split(100, [40, 60]), refuses('2nd place gets more'));
    expect(() => split(100, [100], under: [1800]), refuses('class prize'));
    expect(
      () => split(100, [100], under: [1800, 1800], underDollars: 10),
      refuses('twice'),
    );
    expect(
      () => split(100, [100], under: [1800, 1600], underDollars: 50),
      refuses('whole fund'),
    );
    expect(() => split(3, [50, 30, 20]), refuses('too little'));
  });
}
