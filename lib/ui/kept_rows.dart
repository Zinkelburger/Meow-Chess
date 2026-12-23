import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

/// A table's rows as last built. One typed result changes a few rows of
/// hundreds; the others are handed back as they were, and Flutter skips a
/// widget that is the same one.
///
/// A row's facts are everything it shows. What it does when clicked or keyed
/// must look the event up at that moment, never use what it was built with.
class KeptRows {
  final _rows = <Object, (List<Object?>, Widget)>{};

  /// The row [key] as [build] makes it, or as kept while [facts] are equal.
  Widget keep(Object key, List<Object?> facts, Widget Function() build) {
    final last = _rows[key];
    if (last != null && listEquals(last.$1, facts)) return last.$2;
    final built = build();
    _rows[key] = (facts, built);
    return built;
  }

  /// Forgets every row, as a hot reload must.
  void clear() => _rows.clear();
}
