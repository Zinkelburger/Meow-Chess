import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A table built whole on a page that scrolls: while any of its rows are on
/// screen its [head] stays at the top of the page and its [foot] in sight at
/// the bottom.
class StickyTable extends StatefulWidget {
  const StickyTable({
    required this.head,
    required this.rows,
    this.foot,
    super.key,
  });
  final Widget head;
  final List<Widget> rows;
  final Widget? foot;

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

  /// How much of the page's bottom the foot of [target]'s table can cover.
  static double footOver(BuildContext target) {
    final foot = target
        .findAncestorStateOfType<_StickyTableState>()
        ?._foot
        .currentContext
        ?.findRenderObject();
    return foot is _RenderSticky && foot.sticks ? foot.size.height : 0;
  }

  @override
  State<StickyTable> createState() => _StickyTableState();
}

class _StickyTableState extends State<StickyTable> {
  final _head = GlobalKey(), _foot = GlobalKey();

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
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.rows,
          ),
          if (widget.foot case final foot?)
            _Sticky(key: _foot, foot: true, child: foot),
        ],
      ),
      _Sticky(key: _head, child: widget.head),
    ],
  );
}

/// Scrolls just far enough to show the whole of [target], clear of its
/// table's column heads and foot. What is in sight already never moves.
void revealFully(BuildContext target) {
  for (final policy in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ]) {
    Scrollable.ensureVisible(target, alignmentPolicy: policy);
  }
  final head = StickyTable.headOver(target);
  final foot = StickyTable.footOver(target);
  if (head == 0 && foot == 0) return;
  final scroller = Scrollable.maybeOf(target, axis: Axis.vertical);
  final box = target.findRenderObject();
  final pane = scroller?.context.findRenderObject();
  if (scroller == null || box is! RenderBox || pane is! RenderBox) return;
  final top = box.localToGlobal(Offset.zero, ancestor: pane).dy;
  final under = top + box.size.height - (pane.size.height - foot);
  final by = top < head
      ? top - head
      : under > 0
      ? under
      : 0;
  if (by == 0) return;
  final position = scroller.position;
  position.jumpTo(
    (position.pixels + by).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    ),
  );
}

class _Sticky extends SingleChildRenderObjectWidget {
  const _Sticky({required super.child, this.foot = false, super.key});
  final bool foot;

  @override
  _RenderSticky createRenderObject(BuildContext context) => _RenderSticky(
    Scrollable.maybeOf(context, axis: Axis.vertical),
    foot: foot,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderSticky sticky) =>
      sticky.scroller = Scrollable.maybeOf(context, axis: Axis.vertical);
}

/// Draws its child lower than it was laid out by as much of it as has
/// scrolled off the top, as far as the end of its table; a [foot] higher, by
/// as much as is still below the page. Nothing is laid out again as the page
/// scrolls.
class _RenderSticky extends RenderProxyBox {
  _RenderSticky(this._scroller, {required this.foot});
  final bool foot;

  /// A foot leaves the room to the rows where they have little.
  bool get sticks {
    final pane = _pane;
    return !foot || (pane != null && pane.size.height >= 6 * size.height);
  }

  RenderBox? get _pane {
    final scroller = _scroller;
    if (scroller == null || !scroller.mounted) return null;
    final pane = scroller.context.findRenderObject();
    return pane is RenderBox ? pane : null;
  }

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
    final pane = _pane, table = parent;
    if (pane == null || table is! RenderBox || !sticks) return Offset.zero;
    final top = localToGlobal(Offset.zero, ancestor: pane).dy;
    final at = (parentData! as BoxParentData).offset.dy;
    if (foot) {
      final below = top + size.height - pane.size.height;
      return Offset(0, -below.clamp(0, at).toDouble());
    }
    final gone = -top;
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
