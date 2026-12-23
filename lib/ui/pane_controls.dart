import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// For a form's fields: Enter submits and leaves the cursor where it is.
/// Without it a one-line field gives the cursor up, and what is typed after
/// a refused form goes nowhere.
void keepCursor() {}

/// How wide [text] is on one line, for a place that must be kept the same
/// size whatever it comes to say.
double textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// How tall a box is among a table's buttons: as tall as they are, and
/// taller only where its text needs it.
double toolbarHeight(BuildContext context) =>
    math.max(controlHeight, MediaQuery.textScalerOf(context).scale(20));

/// The compact search box above a table. Its height is locked to the
/// [toolbarHeight] and the clear button's slot is always reserved, so typing never
/// changes the box's size or nudges the controls beside it.
class SearchField extends StatelessWidget {
  const SearchField({
    required this.controller,
    required this.onChanged,
    this.onSubmitted,
    this.onEscape,
    this.focusNode,
    this.width = 200,
    this.enabled = true,
    super.key,
  });
  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback? onSubmitted;

  /// What Esc does while there is a search; without one Esc is not taken.
  final VoidCallback? onEscape;
  final FocusNode? focusNode;

  /// Unscaled width; grows with the text scale.
  final double width;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final height = toolbarHeight(context);
    final empty = controller.text.isEmpty;
    return CallbackShortcuts(
      bindings: {
        if (onEscape case final run? when !empty)
          const SingleActivator(LogicalKeyboardKey.escape): run,
      },
      child: SizedBox(
        width: scaler.scale(width),
        height: height,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          maxLines: 1,
          textAlignVertical: TextAlignVertical.center,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Search',
            hintStyle: TextStyle(color: colors.onSurfaceVariant),
            contentPadding: EdgeInsets.zero,
            prefixIcon: Icon(
              Icons.search,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
            prefixIconConstraints: BoxConstraints.tightFor(
              width: 34,
              height: height,
            ),
            suffixIconConstraints: BoxConstraints.tightFor(
              width: 34,
              height: height,
            ),
            // Always present so the text area keeps one width.
            suffixIcon: ExcludeFocus(
              excluding: empty,
              child: Visibility.maintain(
                visible: !empty,
                child: IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close, size: 16),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  },
                ),
              ),
            ),
          ),
          onChanged: (_) => onChanged(),
          onEditingComplete: keepCursor,
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
        ),
      ),
    );
  }
}

/// The title row above a table pane. It is always at least one control tall,
/// so a pane with round chips and one with a plain title start their tables
/// at the same height and side-by-side panes line up.
class PaneHeading extends StatelessWidget {
  const PaneHeading({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageGutter, 8, pageGutter, 8),
    // Pinned to the top: when one pane's heading wraps (round chips on a
    // narrow pane) and the row grows, both first lines stay on one axis.
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(context).scale(controlHeight),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: child,
        ),
      ),
    ),
  );
}

/// Shows [hint] floating just under [child], over whatever is below, so a
/// passing hint never pushes the page down or pulls it back up. Null shows
/// nothing.
class FloatingHint extends StatefulWidget {
  const FloatingHint({
    required this.child,
    required this.hint,
    this.inset = 0,
    super.key,
  });
  final Widget child;
  final Widget? hint;

  /// How far in from [child]'s left edge the hint starts.
  final double inset;

  @override
  State<FloatingHint> createState() => _FloatingHintState();
}

class _FloatingHintState extends State<FloatingHint> {
  final portal = OverlayPortalController();
  final link = LayerLink();

  @override
  void initState() {
    super.initState();
    portal.show();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CompositedTransformTarget(
      link: link,
      child: OverlayPortal(
        controller: portal,
        overlayChildBuilder: (context) => switch (widget.hint) {
          null => const SizedBox.shrink(),
          final hint => CompositedTransformFollower(
            link: link,
            targetAnchor: Alignment.bottomLeft,
            offset: Offset(widget.inset, 0),
            child: Align(
              alignment: Alignment.topLeft,
              child: IgnorePointer(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Material(
                    elevation: 2,
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: hint,
                    ),
                  ),
                ),
              ),
            ),
          ),
        },
        child: widget.child,
      ),
    );
  }
}
