import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A table built whole on a page that scrolls: while any of its rows are on
/// screen its [head] stays at the top of the page.
class StickyTable extends StatefulWidget {
  const StickyTable({required this.head, required this.rows, super.key});
  final Widget head;
  final List<Widget> rows;

  /// How much of the page's top the column heads of [target]'s table can
  /// cover: none for a table whose heads are outside what scrolls.
  static double headOver(BuildContext target) =>
      target
          .findAncestorStateOfType<_StickyTableState>()
          ?._head
          .currentContext
          ?.size
          ?.height ??
      0;

  @override
  State<StickyTable> createState() => _StickyTableState();
}

class _StickyTableState extends State<StickyTable> {
  final _head = GlobalKey();

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    // Bottom up, so the head is drawn last: over the rows passing under it.
    verticalDirection: VerticalDirection.up,
    children: [
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.rows,
      ),
      _StickyHead(key: _head, child: widget.head),
    ],
  );
}

/// Scrolls just far enough to show the whole of [target], clear of its
/// table's column heads. What is in sight already never moves.
void revealFully(BuildContext target) {
  for (final policy in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ]) {
    Scrollable.ensureVisible(target, alignmentPolicy: policy);
  }
  final covered = StickyTable.headOver(target);
  if (covered == 0) return;
  final scroller = Scrollable.maybeOf(target, axis: Axis.vertical);
  final box = target.findRenderObject();
  final pane = scroller?.context.findRenderObject();
  if (scroller == null || box is! RenderBox || pane is! RenderBox) return;
  final top = box.localToGlobal(Offset.zero, ancestor: pane).dy;
  if (top >= covered) return;
  final position = scroller.position;
  position.jumpTo(
    math.max(position.minScrollExtent, position.pixels - (covered - top)),
  );
}

class _StickyHead extends SingleChildRenderObjectWidget {
  const _StickyHead({required super.child, super.key});

  @override
  _RenderStickyHead createRenderObject(BuildContext context) =>
      _RenderStickyHead(Scrollable.maybeOf(context, axis: Axis.vertical));

  @override
  void updateRenderObject(BuildContext context, _RenderStickyHead head) =>
      head.scroller = Scrollable.maybeOf(context, axis: Axis.vertical);
}

/// Draws its child lower than it was laid out by as much of it as has
/// scrolled off the top, as far as the foot of its table. Nothing is laid out
/// again as the page scrolls.
class _RenderStickyHead extends RenderProxyBox {
  _RenderStickyHead(this._scroller);

  ScrollableState? _scroller;
  ScrollPosition? _position;
  set scroller(ScrollableState? value) {
    _scroller = value;
    if (attached) _listen();
    markNeedsPaint();
  }

  void _listen() {
    final now = _scroller?.position;
    if (identical(now, _position)) return;
    _position?.removeListener(_scrolled);
    _position = now?..addListener(_scrolled);
  }

  void _scrolled() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _position?.removeListener(_scrolled);
    _position = null;
    super.detach();
  }

  Offset get _shift {
    final scroller = _scroller, table = parent;
    if (scroller == null || !scroller.mounted || table is! RenderBox) {
      return Offset.zero;
    }
    final pane = scroller.context.findRenderObject();
    if (pane is! RenderBox) return Offset.zero;
    final gone = -localToGlobal(Offset.zero, ancestor: pane).dy;
    final at = (parentData! as BoxParentData).offset.dy;
    return Offset(
      0,
      gone.clamp(0, math.max(0, table.size.height - at - size.height)),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset + _shift);

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    final shift = _shift;
    transform.translateByDouble(shift.dx, shift.dy, 0, 1);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: _shift,
        position: position,
        hitTest: (result, at) => super.hitTest(result, position: at),
      );
}
