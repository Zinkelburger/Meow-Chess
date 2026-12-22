import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Every tool shares the same reserved column, even while it is closed.
double detailsColumnWidth(double availableWidth) =>
    (availableWidth * 0.48).clamp(0.0, 360.0);

/// Keeps a stable details column so opening a panel never reflows the table.
class PlayerDetailsLayout extends StatelessWidget {
  const PlayerDetailsLayout({
    required this.child,
    this.panel,
    this.expandContent = false,
    this.reserveSpace = true,
    super.key,
  });
  final Widget child;
  final Widget? panel;
  final bool expandContent;
  final bool reserveSpace;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final panelWidth = panel == null && !reserveSpace
          ? 0.0
          : detailsColumnWidth(constraints.maxWidth);
      final contentWidth = (constraints.maxWidth - panelWidth).clamp(
        0.0,
        expandContent ? double.infinity : 1100.0,
      );
      // Small windows can scroll across the table and details together.
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: constraints.maxWidth < contentWidth + panelWidth
              ? contentWidth + panelWidth
              : constraints.maxWidth,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: contentWidth, child: child),
              const Spacer(),
              SizedBox(
                key: const ValueKey('player-details-area'),
                width: panelWidth,
                child: panel == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: panel,
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A panel docked beside a table. Esc or the close button calls [onClose].
class SidePanel extends StatelessWidget {
  const SidePanel({
    required this.title,
    required this.onClose,
    required this.children,
    this.footer = const [],
    this.width = 360,
    this.scrolls = true,
    this.backLabel,
    super.key,
  });
  final String title;
  final VoidCallback onClose;

  /// The panel this one was opened from, when closing returns there
  /// rather than to the table: named above the title as the way back.
  final String? backLabel;
  final List<Widget> children;
  final List<Widget> footer;
  final double width;

  /// False when the single child fills the panel and scrolls itself.
  final bool scrolls;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // A fresh scope lets field autofocus take over from the workspace.
    return FocusScope(
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
        child: Container(
          width: width,
          margin: const EdgeInsets.fromLTRB(0, 0, 24, 16),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLowest,
            border: Border.all(color: colors.outlineVariant),
          ),
          // List tiles inside draw their highlight on this.
          child: Material(
            type: MaterialType.transparency,
            child: LayoutBuilder(
              builder: (context, box) => Column(
                children: [
                  if (backLabel case final back?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('panel-back'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(fontSize: 13),
                          ),
                          icon: const Icon(Icons.arrow_back, size: 16),
                          label: Text(
                            back,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: onClose,
                        ),
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      backLabel == null ? 8 : 0,
                      8,
                      8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          tooltip: backLabel == null
                              ? 'Close (Esc)'
                              : 'Back to $backLabel (Esc)',
                          icon: const Icon(Icons.close),
                          onPressed: onClose,
                        ),
                      ],
                    ),
                  ),
                  const Divider(),
                  Expanded(
                    child: scrolls
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: children,
                            ),
                          )
                        : children.single,
                  ),
                  if (footer.isNotEmpty) ...[
                    const Divider(height: 1),
                    // In a low window with large text the footer scrolls
                    // rather than push the fields out.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight * 0.6,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: footer,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled part of a panel that opens and closes in place, instantly.
/// Closed, it shows [summary] so the value reads without opening it.
class DisclosureGroup extends StatefulWidget {
  const DisclosureGroup({
    required this.title,
    required this.open,
    required this.onToggle,
    required this.children,
    this.summary,
    this.summaryColor,
    this.focusNode,
    this.locked = false,
    this.headerKey,
    this.nested = false,
    super.key,
  });
  final String title;
  final bool open;
  final VoidCallback onToggle;
  final List<Widget> children;
  final String? summary;
  final Color? summaryColor;
  final FocusNode? focusNode;

  /// A lock glyph before the summary: the values inside are fixed now
  /// (set before round 1) and read rather than edit.
  final bool locked;

  /// Identifies the header button: tests tap it and read its semantics
  /// (title as label, the closed summary as value).
  final Key? headerKey;

  /// A group inside a group: a field-sized header with no rule above, its
  /// contents indented under the chevron.
  final bool nested;

  @override
  State<DisclosureGroup> createState() => _DisclosureGroupState();
}

class _DisclosureGroupState extends State<DisclosureGroup> {
  bool focused = false, hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final summary = widget.open ? null : widget.summary;
    final header = Semantics(
      key: widget.headerKey,
      container: true,
      button: true,
      expanded: widget.open,
      label: widget.title,
      value: summary,
      excludeSemantics: true,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => focused = v),
        onShowHoverHighlight: (v) => setState(() => hovered = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onToggle();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Container(
            constraints: BoxConstraints(minHeight: widget.nested ? 36 : 44),
            padding: EdgeInsets.symmetric(
              horizontal: 4,
              vertical: widget.nested ? 6 : 8,
            ),
            decoration: BoxDecoration(
              color: hovered ? colors.onSurface.withValues(alpha: 0.04) : null,
              borderRadius: BorderRadius.circular(4),
              border: focused
                  ? Border.all(color: focusRing(colors), width: focusRingWidth)
                  : null,
            ),
            child: Row(
              children: [
                Icon(
                  widget.open ? Icons.expand_more : Icons.chevron_right,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                // Large text wraps the summary under the title, never clips.
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    children: [
                      Text(
                        widget.title,
                        style: widget.nested
                            ? Theme.of(context).textTheme.labelLarge
                            : Theme.of(context).textTheme.titleMedium,
                      ),
                      if (summary != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.locked) ...[
                              Icon(
                                Icons.lock_outline,
                                size: 16,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                            ],
                            // Long summaries at large text take two lines,
                            // then truncate; the full text is inside.
                            Flexible(
                              child: Text(
                                summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color:
                                      widget.summaryColor ??
                                      colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.nested) const Divider(height: 1),
        header,
        if (widget.open)
          Padding(
            padding: widget.nested
                ? const EdgeInsets.only(left: 28, top: 4, bottom: 4)
                : const EdgeInsets.only(top: 4, bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: widget.children,
            ),
          ),
      ],
    );
  }
}
