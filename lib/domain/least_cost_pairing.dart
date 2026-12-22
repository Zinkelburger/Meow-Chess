import 'dart:typed_data';

/// The cheapest way to pair all of `0 ..< n` with each other, or null when
/// no pairing covers everyone.
///
/// [cost] gives the cost of pairing `i` with `j` (`i < j`, zero or more), or
/// null when the two may not meet. Costs must stay below [maxPairCost].
///
/// `partner` is one cheapest pairing. `usable` marks every pair found in any
/// cheapest pairing (and perhaps a few that are in none), so a caller with
/// further wishes can look among those pairs alone.
///
/// This is Edmonds' primal-dual blossom algorithm on a dense graph, in
/// O(n³): exact, with no search limit. `least_cost_pairing_test.dart` checks
/// it against every possible pairing of small fields.
({List<int> partner, List<List<bool>> usable})? leastCostPairing(
  int n,
  int? Function(int i, int j) cost,
) {
  if (n.isOdd) return null;
  if (n == 0) return (partner: const [], usable: const []);
  return _Blossoms(n, cost).solve();
}

/// Keeps every sum the algorithm forms exact in JavaScript's 53-bit
/// integers as well as in native code.
const maxPairCost = 1 << 45;

class _Blossoms {
  _Blossoms(this.n, int? Function(int i, int j) cost)
    : size = n + n ~/ 2 + 2,
      last = n {
    from = Int32List(size * size);
    to = Int32List(size * size);
    weight = Float64List(size * size);
    within = Int32List(size * (n + 1));
    label = Float64List(size);
    match = Int32List(size);
    slack = Int32List(size);
    top = Int32List(size);
    parent = Int32List(size);
    side = Int32List(size);
    visited = Int32List(size);
    petals = List.generate(size, (_) => <int>[]);
    var dearest = 0;
    final costs = <int?>[];
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final c = cost(i, j);
        assert(c == null || (c >= 0 && c < maxPairCost));
        costs.add(c);
        if (c != null && c > dearest) dearest = c;
      }
    }
    // Weights are positive for every allowed pair; zero means no edge. They
    // are even, so that all starting labels are too: unpaired vertices then
    // always differ by an even amount and every step stays a whole number.
    var k = 0;
    for (var u = 1; u <= n; u++) {
      for (var v = u + 1; v <= n; v++) {
        final c = costs[k++];
        final w = c == null ? 0.0 : 2.0 * (dearest + 1 - c);
        _set(u, v, u, v, w);
        _set(v, u, v, u, w);
      }
    }
    for (var u = 1; u <= n; u++) {
      top[u] = u;
      within[u * (n + 1) + u] = u;
      // Everyone must be paired, so vertices need not start level: each
      // starts at its own best edge, which makes many edges usable at once.
      for (var v = 1; v <= n; v++) {
        if (weight[u * size + v] > label[u]) label[u] = weight[u * size + v];
      }
    }
    for (var u = 1; u <= n; u++) {
      for (var v = u + 1; v <= n && match[u] == 0; v++) {
        if (match[v] == 0 && weight[u * size + v] > 0 && _gap(u, v) == 0) {
          match[u] = v;
          match[v] = u;
          _paired += 2;
        }
      }
    }
  }

  /// Vertices are 1..n; n+1.. are contracted blossoms; 0 is none.
  final int n, size;

  /// The highest blossom number used so far.
  int last;

  /// For each pair of (contracted) vertices, the original edge that joins
  /// them and its weight. Doubles hold the integers exactly.
  late final Int32List from, to;
  late final Float64List weight, label;

  /// For blossom b and vertex x, the petal of b that contains x, or 0.
  late final Int32List within;
  late final Int32List match, slack, top, parent, side, visited;
  late final List<List<int>> petals;
  var _queue = <int>[];
  var _stamp = 0, _paired = 0;

  void _set(int a, int b, int u, int v, double w) {
    final at = a * size + b;
    from[at] = u;
    to[at] = v;
    weight[at] = w;
  }

  /// How far the edge joining [a] and [b] is from being usable.
  double _gap(int a, int b) {
    final at = a * size + b;
    final u = from[at], v = to[at];
    return label[u] + label[v] - weight[u * size + v] * 2;
  }

  void _updateSlack(int u, int x) {
    if (slack[x] == 0 || _gap(u, x) < _gap(slack[x], x)) slack[x] = u;
  }

  void _findSlack(int x) {
    slack[x] = 0;
    for (var u = 1; u <= n; u++) {
      if (weight[u * size + x] > 0 && top[u] != x && side[top[u]] == 0) {
        _updateSlack(u, x);
      }
    }
  }

  void _enqueue(int x) {
    if (x <= n) {
      _queue.add(x);
    } else {
      petals[x].forEach(_enqueue);
    }
  }

  void _setTop(int x, int b) {
    top[x] = b;
    if (x > n) {
      for (final p in petals[x]) {
        _setTop(p, b);
      }
    }
  }

  /// The even position of petal [xr] in [b], turning the cycle if needed.
  int _position(int b, int xr) {
    final cycle = petals[b];
    final at = cycle.indexOf(xr);
    if (at.isEven) return at;
    petals[b] = [cycle.first, ...cycle.skip(1).toList().reversed];
    return cycle.length - at;
  }

  void _setMatch(int u, int v) {
    final at = u * size + v;
    match[u] = to[at];
    if (u <= n) return;
    final xr = within[u * (n + 1) + from[at]];
    final p = _position(u, xr);
    final cycle = petals[u];
    for (var i = 0; i < p; i++) {
      _setMatch(cycle[i], cycle[i ^ 1]);
    }
    _setMatch(xr, v);
    petals[u] = [...cycle.skip(p), ...cycle.take(p)];
  }

  void _augment(int u, int v) {
    while (true) {
      final next = top[match[u]];
      _setMatch(u, v);
      if (next == 0) return;
      _setMatch(next, top[parent[next]]);
      u = top[parent[next]];
      v = next;
    }
  }

  int _commonAncestor(int u, int v) {
    _stamp++;
    while (u != 0 || v != 0) {
      if (u != 0) {
        if (visited[u] == _stamp) return u;
        visited[u] = _stamp;
        u = top[match[u]];
        if (u != 0) u = top[parent[u]];
      }
      final swap = u;
      u = v;
      v = swap;
    }
    return 0;
  }

  void _contract(int u, int ancestor, int v) {
    var b = n + 1;
    while (b <= last && top[b] != 0) {
      b++;
    }
    if (b > last) last++;
    label[b] = 0;
    side[b] = 0;
    match[b] = match[ancestor];
    final up = <int>[], down = <int>[];
    for (final (start, list) in [(u, up), (v, down)]) {
      for (var x = start; x != ancestor;) {
        final y = top[match[x]];
        list
          ..add(x)
          ..add(y);
        _enqueue(y);
        x = top[parent[y]];
      }
    }
    petals[b] = [ancestor, ...up.reversed, ...down];
    _setTop(b, b);
    for (var x = 1; x <= last; x++) {
      weight[b * size + x] = 0;
      weight[x * size + b] = 0;
    }
    within.fillRange(b * (n + 1), (b + 1) * (n + 1), 0);
    for (final petal in petals[b]) {
      for (var x = 1; x <= last; x++) {
        // A petal's missing edge must not displace a real one.
        if (weight[petal * size + x] == 0) continue;
        if (weight[b * size + x] == 0 || _gap(petal, x) < _gap(b, x)) {
          final out = petal * size + x, back = x * size + petal;
          _set(b, x, from[out], to[out], weight[out]);
          _set(x, b, from[back], to[back], weight[back]);
        }
      }
      for (var x = 1; x <= n; x++) {
        if (within[petal * (n + 1) + x] != 0) within[b * (n + 1) + x] = petal;
      }
    }
    _findSlack(b);
  }

  void _expand(int b) {
    for (final petal in petals[b]) {
      _setTop(petal, petal);
    }
    final xr = within[b * (n + 1) + from[b * size + parent[b]]];
    final p = _position(b, xr);
    final cycle = petals[b];
    for (var i = 0; i < p; i += 2) {
      final x = cycle[i], y = cycle[i + 1];
      parent[x] = from[y * size + x];
      side[x] = 1;
      side[y] = 0;
      slack[x] = 0;
      _findSlack(y);
      _enqueue(y);
    }
    side[xr] = 1;
    parent[xr] = parent[b];
    for (var i = p + 1; i < cycle.length; i++) {
      side[cycle[i]] = -1;
      _findSlack(cycle[i]);
    }
    top[b] = 0;
  }

  /// Follows a usable edge; true when it completed an augmenting path.
  bool _follow(int a, int b) {
    final at = a * size + b;
    final u = top[from[at]], v = top[to[at]];
    if (side[v] == -1) {
      parent[v] = from[at];
      side[v] = 1;
      final next = top[match[v]];
      slack[v] = 0;
      slack[next] = 0;
      side[next] = 0;
      _enqueue(next);
    } else if (side[v] == 0) {
      final ancestor = _commonAncestor(u, v);
      if (ancestor == 0) {
        _augment(u, v);
        _augment(v, u);
        return true;
      }
      _contract(u, ancestor, v);
    }
    return false;
  }

  /// Pairs two more vertices; false when nobody else can be paired.
  bool _grow() {
    side.fillRange(0, last + 1, -1);
    slack.fillRange(0, last + 1, 0);
    _queue = [];
    for (var x = 1; x <= last; x++) {
      if (top[x] == x && match[x] == 0) {
        parent[x] = 0;
        side[x] = 0;
        _enqueue(x);
      }
    }
    if (_queue.isEmpty) return false;
    while (true) {
      for (var head = 0; head < _queue.length; head++) {
        final u = _queue[head];
        if (side[top[u]] == 1) continue;
        for (var v = 1; v <= n; v++) {
          if (weight[u * size + v] == 0 || top[u] == top[v]) continue;
          if (_gap(u, v) == 0) {
            if (_follow(u, v)) return true;
          } else {
            _updateSlack(u, top[v]);
          }
        }
      }
      var d = double.infinity;
      assert(label.every((x) => x == x.truncateToDouble()));
      for (var b = n + 1; b <= last; b++) {
        if (top[b] == b && side[b] == 1 && label[b] / 2 < d) d = label[b] / 2;
      }
      for (var x = 1; x <= last; x++) {
        if (top[x] != x || slack[x] == 0 || side[x] == 1) continue;
        final gap = _gap(slack[x], x) / (side[x] == 0 ? 2 : 1);
        if (gap < d) d = gap;
      }
      if (d == double.infinity) return false;
      for (var u = 1; u <= n; u++) {
        // Labels may go below zero: everyone must be paired, so an
        // unpaired vertex is never an acceptable end.
        if (side[top[u]] == 0) {
          label[u] -= d;
        } else if (side[top[u]] == 1) {
          label[u] += d;
        }
      }
      for (var b = n + 1; b <= last; b++) {
        if (top[b] != b) continue;
        if (side[b] == 0) {
          label[b] += d * 2;
        } else if (side[b] == 1) {
          label[b] -= d * 2;
        }
      }
      _queue = [];
      for (var x = 1; x <= last; x++) {
        if (top[x] == x &&
            slack[x] != 0 &&
            top[slack[x]] != x &&
            _gap(slack[x], x) == 0) {
          if (_follow(slack[x], x)) return true;
        }
      }
      for (var b = n + 1; b <= last; b++) {
        if (top[b] == b && side[b] == 1 && label[b] == 0) _expand(b);
      }
    }
  }

  /// The original vertices inside [x].
  List<int> _inside(int x) =>
      x <= n ? [x] : [for (final p in petals[x]) ..._inside(p)];

  /// Marks the pairs with no slack between different parts of [parts]. An
  /// edge inside a blossom also carries the labels of the blossoms around it.
  void _mark(List<int> parts, double around, List<List<bool>> usable) {
    final groups = [for (final p in parts) _inside(p)];
    for (var i = 0; i < parts.length; i++) {
      for (var j = i + 1; j < parts.length; j++) {
        for (final u in groups[i]) {
          for (final v in groups[j]) {
            if (weight[u * size + v] > 0 && _gap(u, v) + around == 0) {
              usable[u - 1][v - 1] = usable[v - 1][u - 1] = true;
            }
          }
        }
      }
      if (parts[i] > n) {
        _mark(petals[parts[i]], around + label[parts[i]], usable);
      }
    }
  }

  ({List<int> partner, List<List<bool>> usable})? solve() {
    for (; _paired < n; _paired += 2) {
      if (!_grow()) return null;
    }
    final usable = [for (var i = 0; i < n; i++) List.filled(n, false)];
    _mark(
      [
        for (var x = 1; x <= last; x++)
          if (top[x] == x) x,
      ],
      0,
      usable,
    );
    return (
      partner: [for (var u = 1; u <= n; u++) match[u] - 1],
      usable: usable,
    );
  }
}
