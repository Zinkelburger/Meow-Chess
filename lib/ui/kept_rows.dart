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

/// Keeps a row of a lazy list while [node] in it has focus. A focused row
/// scrolled out of sight would otherwise be dropped, and focus would fall to
/// whatever had it before: keys typed next would land there.
class KeepWhileFocused extends StatefulWidget {
  const KeepWhileFocused({required this.node, required this.child, super.key});
  final FocusNode node;
  final Widget child;

  @override
  State<KeepWhileFocused> createState() => _KeepWhileFocusedState();
}

class _KeepWhileFocusedState extends State<KeepWhileFocused>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.node.hasFocus;

  @override
  void initState() {
    super.initState();
    widget.node.addListener(updateKeepAlive);
  }

  @override
  void didUpdateWidget(KeepWhileFocused old) {
    super.didUpdateWidget(old);
    if (old.node == widget.node) return;
    old.node.removeListener(updateKeepAlive);
    widget.node.addListener(updateKeepAlive);
    updateKeepAlive();
  }

  @override
  void dispose() {
    widget.node.removeListener(updateKeepAlive);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
