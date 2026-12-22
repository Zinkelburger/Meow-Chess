import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/least_cost_pairing.dart';

/// The least total cost over every possible pairing, or null.
int? everyPairing(List<int> left, int? Function(int, int) cost) {
  if (left.isEmpty) return 0;
  int? best;
  for (var k = 1; k < left.length; k++) {
    final c = cost(left.first, left[k]);
    if (c == null) continue;
    final rest = everyPairing([
      for (var i = 1; i < left.length; i++)
        if (i != k) left[i],
    ], cost);
    if (rest != null && (best == null || c + rest < best)) best = c + rest;
  }
  return best;
}

void main() {
  test('agrees with trying every pairing, on 3,000 random fields', () {
    final rng = Random(11);
    var impossible = 0;
    for (var trial = 0; trial < 3000; trial++) {
      final n = 2 * (1 + rng.nextInt(5));
      // From nearly complete to very sparse; small costs make many ties,
      // large ones reach the size the pairing engine uses.
      final density = rng.nextDouble();
      final scale = const [1, 3, 50, 1 << 30][rng.nextInt(4)];
      final step = scale == 1 << 30 ? 1 << 14 : 1;
      final table = [
        for (var i = 0; i < n; i++)
          [
            for (var j = 0; j < n; j++)
              rng.nextDouble() < density ? rng.nextInt(scale) * step : null,
          ],
      ];
      int? cost(int i, int j) => i < j ? table[i][j] : table[j][i];
      final want = everyPairing([for (var i = 0; i < n; i++) i], cost);
      final got = leastCostPairing(n, cost);
      if (want == null) {
        impossible++;
        expect(got, isNull, reason: 'trial $trial');
        continue;
      }
      expect(got, isNotNull, reason: 'trial $trial');
      final partner = got!.partner;
      var total = 0;
      for (var i = 0; i < n; i++) {
        expect(partner[partner[i]], i, reason: 'trial $trial: partners agree');
        if (i < partner[i]) total += cost(i, partner[i])!;
      }
      expect(total, want, reason: 'trial $trial');
      // No pair of any cheapest pairing is missing from the usable ones.
      for (var i = 0; i < n; i++) {
        for (var j = i + 1; j < n; j++) {
          final c = cost(i, j);
          if (c == null || got.usable[i][j]) continue;
          final rest = everyPairing([
            for (var k = 0; k < n; k++)
              if (k != i && k != j) k,
          ], cost);
          expect(
            rest == null || rest + c > want,
            isTrue,
            reason: 'trial $trial: $i-$j is in a cheapest pairing',
          );
        }
      }
    }
    // Both kinds of field were really tried.
    expect(impossible, inInclusiveRange(250, 2750));
  });

  test('an odd field has no pairing and an empty one is paired', () {
    expect(leastCostPairing(3, (_, _) => 0), isNull);
    expect(leastCostPairing(0, (_, _) => 0)!.partner, isEmpty);
  });

  test('a large field is solved promptly', () {
    final rng = Random(5);
    const n = 300;
    final table = [
      for (var i = 0; i < n; i++) [for (var j = 0; j < n; j++) rng.nextInt(99)],
    ];
    final watch = Stopwatch()..start();
    final got = leastCostPairing(
      n,
      (i, j) => (i + j) % 7 == 0 ? null : table[i][j],
    );
    expect(got, isNotNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    printOnFailure('${watch.elapsedMilliseconds} ms');
  });
}
