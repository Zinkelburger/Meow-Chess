import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'desktop_window.dart';
import 'pane_controls.dart' show textWidth;
import 'theme.dart';
import 'workspace_pages.dart' show PageTabs, TaskView;

/// Workspace shortcuts use Command on a Mac and Ctrl elsewhere.
bool get macShortcuts => defaultTargetPlatform == TargetPlatform.macOS;

/// A workspace shortcut as the platform writes it: ⌘⇧Z, or Ctrl+Shift+Z.
String shortcutLabel(String key, {bool shift = false}) => macShortcuts
    ? '⌘${shift ? '⇧' : ''}$key'
    : 'Ctrl+${shift ? 'Shift+' : ''}$key';

/// The History shortcut: ⌘H hides the app on a Mac, so ⌘Y there, as in
/// browsers.
String get historyShortcut => shortcutLabel(macShortcuts ? 'Y' : 'H');

/// The keyboard-shortcut list's own shortcut, beside F1 for Help. The same
/// key on every keyboard layout, which a punctuation key is not.
String get keyboardHelpShortcut => macShortcuts ? '⇧F1' : 'Shift+F1';

/// The most the top bar gives the event name, at the normal text size. A
/// longer name takes two lines.
const _nameRoom = 320.0;

/// The top bar: the event name (which opens event details), the page tabs,
/// then the event's tools at the right.
///
/// The name has a place of one width, whatever it is, so the page tabs start
/// where they started when the event opened. As the window narrows or the
/// text grows, first the tools lose their words, Close event last; then the
/// name's place shrinks; then the page tabs take a line of their own. Only
/// the window and the text size decide it.
class WorkspaceTopBar extends StatelessWidget {
  const WorkspaceTopBar({
    required this.eventName,
    required this.eventOpen,
    required this.onToggleEvent,
    required this.view,
    required this.onGo,
    required this.helpOpen,
    required this.onHelp,
    required this.rulingsOpen,
    required this.onRulings,
    required this.keyboardHelpOpen,
    required this.onKeyboardHelp,
    required this.undoRedo,
    required this.historyOpen,
    required this.onToggleHistory,
    required this.onTheme,
    required this.onClose,
    this.checkOpen = false,
    this.onCheck,
    this.scoreboardOpen = false,
    this.onScoreboard,
    super.key,
  });
  final String eventName;
  final bool eventOpen, helpOpen, rulingsOpen, keyboardHelpOpen, historyOpen;
  final VoidCallback onToggleEvent, onHelp, onRulings, onKeyboardHelp;
  final VoidCallback onToggleHistory, onTheme, onClose;

  /// The page shown, and what a page tab does.
  final TaskView view;
  final ValueChanged<TaskView> onGo;

  /// The Undo and Redo buttons, [UndoRedoButtons]. They name the last
  /// change, so they are handed in to follow the event by themselves: a
  /// typed result then leaves the rest of the bar alone.
  final Widget undoRedo;

  /// The event check and the scoreboard panels; a null callback leaves
  /// the button out.
  final bool checkOpen, scoreboardOpen;
  final VoidCallback? onCheck, onScoreboard;

  @override
  Widget build(BuildContext context) => WorkspaceToolbar(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final spare = width - PageTabs.widthOf(context) - 16 - 24;
        // What the name is left with beside the tabs and the tools.
        double left(_Words words) => spare - _toolsWidth(context, words);
        final words = _Words.values.firstWhere(
          (w) => left(w) >= _nameRoom * scale,
          orElse: () => _Words.none,
        );
        final tools = _tools(context, words);
        if (left(words) >= 200 * scale) {
          return Row(
            children: [
              _name(context, math.min(left(words), _nameRoom * scale)),
              const SizedBox(width: 16),
              PageTabs(view: view, onGo: onGo),
              const Spacer(),
              tools,
            ],
          );
        }
        final tabs = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: PageTabs(view: view, onGo: onGo),
        );
        final beside = width - 16 - _toolsWidth(context, words);
        // A browser window can be narrower still than the desktop allows.
        final cramped = beside < 160 * scale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cramped)
              Align(
                alignment: Alignment.centerLeft,
                child: _name(context, width),
              )
            else
              Row(
                children: [
                  _name(context, beside),
                  const SizedBox(width: 16),
                  tools,
                ],
              ),
            const SizedBox(height: 4),
            tabs,
            if (cramped)
              Align(
                alignment: Alignment.centerRight,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: tools,
                ),
              ),
          ],
        );
      },
    ),
  );

  /// The event name in a place [width] wide and always as tall as two lines
  /// of it, so a new name moves nothing.
  Widget _name(BuildContext context, double width) {
    final colors = Theme.of(context).colorScheme;
    // Less the button's padding, the pencil and the gap before it.
    final room = math.max(0.0, width - 24 - 16 - 8);
    TextStyle size(double size) =>
        TextStyle(fontWeight: FontWeight.w600, fontSize: size, height: 1.15);
    bool fits(TextStyle style, int lines) {
      final painter = TextPainter(
        text: TextSpan(
          text: eventName,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: lines,
      )..layout(maxWidth: room);
      final whole = !painter.didExceedMaxLines;
      painter.dispose();
      return whole;
    }

    // One line, or two a little smaller, and only then cut.
    final ways = [(size(15), 1), (size(14), 2), (size(13), 2)];
    final whole = ways.where((w) => fits(w.$1, w.$2)).firstOrNull;
    final cut = whole == null;
    final (style, lines) = whole ?? ways.last;
    return SizedBox(
      width: width,
      height: MediaQuery.textScalerOf(context).scale(controlHeight),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: cut ? '$eventName\nEvent details' : 'Event details',
          child: TextButton(
            key: const ValueKey('event-details'),
            onPressed: onToggleEvent,
            style: TextButton.styleFrom(
              foregroundColor: colors.onSurface,
              backgroundColor: eventOpen
                  ? colors.surfaceContainerHighest
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    eventName,
                    maxLines: lines,
                    overflow: TextOverflow.ellipsis,
                    // The pencil stays beside the words.
                    textWidthBasis: TextWidthBasis.longestLine,
                    style: style,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The room [_tools] takes.
  double _toolsWidth(BuildContext context, _Words words) {
    double tool(String label, {bool named = false}) =>
        named ? _toolWidth(context, label) : _iconSize;
    final all = words == _Words.all;
    return tool('Rulings', named: all) +
        (onCheck == null ? 0 : tool('Check event', named: all)) +
        (onScoreboard == null ? 0 : tool('Scoreboard', named: all)) +
        // Help, Keyboard, Undo, Redo, History and the theme.
        6 * _iconSize +
        2 * _dividerWidth +
        _beforeClose +
        tool('Close event', named: words != _Words.none);
  }

  Widget _tools(BuildContext context, _Words words) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final all = words == _Words.all;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tool(
          colors,
          Icons.gavel,
          'Rulings, penalties and appeals',
          onRulings,
          word: all ? 'Rulings' : null,
          selected: rulingsOpen,
          key: const ValueKey('rulings'),
        ),
        if (onCheck != null)
          _tool(
            colors,
            Icons.fact_check_outlined,
            'Check event',
            onCheck,
            word: all ? 'Check event' : null,
            selected: checkOpen,
            key: const ValueKey('check-event'),
          ),
        if (onScoreboard != null)
          _tool(
            colors,
            Icons.tv_outlined,
            'Scoreboard for a second screen',
            onScoreboard,
            word: all ? 'Scoreboard' : null,
            selected: scoreboardOpen,
            key: const ValueKey('scoreboard'),
          ),
        _tool(
          colors,
          Icons.help_outline,
          'Help (F1)',
          onHelp,
          selected: helpOpen,
          key: const ValueKey('help'),
        ),
        _tool(
          colors,
          Icons.keyboard_outlined,
          'Keyboard shortcuts ($keyboardHelpShortcut)',
          onKeyboardHelp,
          selected: keyboardHelpOpen,
          key: const ValueKey('keyboard-help'),
        ),
        _divider(colors),
        undoRedo,
        _tool(
          colors,
          Icons.history,
          historyOpen
              ? 'Hide history ($historyShortcut)'
              : 'History ($historyShortcut)',
          onToggleHistory,
          selected: historyOpen,
        ),
        _divider(colors),
        _tool(
          colors,
          dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          dark ? 'Light mode' : 'Dark mode',
          onTheme,
        ),
        // A way out, unlike the × that closes a panel, and set apart from
        // the button beside it.
        const SizedBox(width: _beforeClose),
        _tool(
          colors,
          Icons.logout,
          'Close event',
          onClose,
          word: words == _Words.none ? null : 'Close event',
          key: const ValueKey('close-event'),
        ),
      ],
    );
  }

  static const _iconSize = 36.0, _dividerWidth = 17.0, _beforeClose = 12.0;

  /// How wide [_tool] is with [word] beside its icon.
  static double _toolWidth(BuildContext context, String word) =>
      8 + 18 + 6 + textWidth(context, word, buttonTextOf(14)).ceil() + 8;

  static Widget _divider(ColorScheme colors) => SizedBox(
    height: 20,
    child: VerticalDivider(width: _dividerWidth, color: colors.outlineVariant),
  );

  /// One of the bar's tools: its icon, with [word] beside it where there is
  /// room, and [tooltip] either way.
  static Widget _tool(
    ColorScheme colors,
    IconData icon,
    String tooltip,
    VoidCallback? action, {
    String? word,
    bool selected = false,
    Key? key,
  }) {
    final background = selected ? colors.surfaceContainerHighest : null;
    final ink = selected ? colors.onSurface : colors.onSurfaceVariant;
    if (word == null) {
      return IconButton(
        key: key,
        icon: Icon(icon, size: 20),
        tooltip: tooltip,
        onPressed: action,
        isSelected: selected,
        style: IconButton.styleFrom(
          backgroundColor: background,
          fixedSize: const Size.square(_iconSize),
          minimumSize: const Size.square(_iconSize),
          padding: EdgeInsets.zero,
          // Chosen, it is backed as the tools with words are.
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        color: ink,
        disabledColor: colors.onSurface.withValues(alpha: 0.35),
      );
    }
    return Tooltip(
      message: tooltip,
      // A tooltip that only repeats the word would be read out twice.
      excludeFromSemantics: tooltip == word,
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          child: TextButton(
            key: key,
            onPressed: action,
            style: TextButton.styleFrom(
              foregroundColor: ink,
              backgroundColor: background,
              textStyle: buttonTextOf(14),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: 6),
                Text(word),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Which of the top bar's tools have their word beside them.
enum _Words { all, close, none }

/// Undo and Redo in the top bar, each naming what it would change.
class UndoRedoButtons extends StatelessWidget {
  const UndoRedoButtons({
    required this.undoLabel,
    required this.onUndo,
    required this.redoLabel,
    required this.onRedo,
    super.key,
  });

  /// What Undo and Redo would change, named in their tooltips.
  final String? undoLabel, redoLabel;

  /// Null when there is nothing to undo or redo.
  final VoidCallback? onUndo, onRedo;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        WorkspaceTopBar._tool(
          colors,
          Icons.undo,
          onUndo != null
              ? 'Undo $undoLabel (${shortcutLabel('Z')})'
              : 'Nothing to undo',
          onUndo,
          key: const ValueKey('undo'),
        ),
        WorkspaceTopBar._tool(
          colors,
          Icons.redo,
          onRedo != null
              ? 'Redo $redoLabel (${shortcutLabel('Z', shift: true)})'
              : 'Nothing to redo',
          onRedo,
          key: const ValueKey('redo'),
        ),
      ],
    );
  }
}
