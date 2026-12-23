import 'package:flutter/widgets.dart';

/// Whether focus is on nothing in particular: on no control at all, on one
/// that is gone, as when a closed panel gives it back to the menu it was
/// opened from, or on something around [context], as when the workspace holds it for its
/// shortcuts. A view may then take it without taking it from a field, a
/// button or a panel.
bool focusIsIdle(BuildContext context) {
  final primary = FocusManager.instance.primaryFocus;
  final around = Focus.maybeOf(context, scopeOk: true, createDependency: false);
  return primary == null ||
      primary.context?.mounted == false ||
      primary == around ||
      (around?.ancestors.contains(primary) ?? false);
}

/// Takes focus off whatever has it, leaving it with what is around
/// [context], so no key typed next lands on a control while the workspace's
/// shortcuts still work.
void dropFocus(BuildContext context) {
  final around = Focus.maybeOf(context, scopeOk: true, createDependency: false);
  final holder = [?around, ...?around?.ancestors]
      .where((node) => node is! FocusScopeNode && node.canRequestFocus)
      .firstOrNull;
  if (holder == null) {
    FocusManager.instance.primaryFocus?.unfocus();
  } else {
    holder.requestFocus();
  }
}

/// Focuses [node] and forgets what had the focus before it. When a control
/// goes, Flutter hands its focus back to the one before: on the boards that
/// was a board finished long ago, whose result the next key replaced.
void focusAlone(FocusNode node) => node
  ..requestFocus()
  // Only this empties the list kept for going back.
  ..unfocus()
  ..requestFocus();

/// Focus nodes made on demand for keyed widgets, such as one score box per
/// game, and freed once their widgets are no longer shown. Without the
/// freeing, a view that stays open all event keeps a node for every game
/// of every round ever posted.
class FocusNodePool {
  FocusNodePool(this._create);

  /// Makes the node for a key the first time it is asked for.
  final FocusNode Function(String key) _create;
  final _nodes = <String, FocusNode>{};

  /// The node for [key], if one has been made and not freed.
  FocusNode? operator [](String? key) => _nodes[key];

  /// The node for [key], made now if it does not exist.
  FocusNode node(String key) => _nodes.putIfAbsent(key, () => _create(key));

  /// The keys that have a node.
  Iterable<String> get keys => _nodes.keys;

  /// Whether any node has focus.
  bool get hasFocus => _nodes.values.any((node) => node.hasFocus);

  /// The key whose node has primary focus, if one does.
  String? get focusedKey => _nodes.entries
      .where((entry) => entry.value.hasPrimaryFocus)
      .firstOrNull
      ?.key;

  /// Whether any node has primary focus.
  bool get hasPrimaryFocus => focusedKey != null;

  /// Frees every node whose key is not in [shown], the keys this build
  /// shows. Called while building: a freed node's Focus widget leaves the
  /// tree only as this frame lays out, so the node is disposed once the
  /// frame ends, and asking for its key meanwhile makes a fresh node.
  void retainOnly(Set<String> shown) {
    final stale = [
      for (final MapEntry(:key, :value) in _nodes.entries)
        if (!shown.contains(key)) value,
    ];
    if (stale.isEmpty) return;
    _nodes.removeWhere((key, _) => !shown.contains(key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in stale) {
        node.dispose();
      }
    });
  }

  /// Disposes every node; the pool is not used afterwards.
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    _nodes.clear();
  }
}
