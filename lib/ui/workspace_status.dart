import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../application/tournament_controller.dart';
import 'pane_controls.dart' show textWidth;
import 'theme.dart';

/// What the last change did, shown in the [NoticeSlot] for a while.
class _Notice {
  const _Notice(this.message, this.head, {required this.undo});
  final String message;

  /// The version of the event the notice speaks of. Once the event is on
  /// another one, the notice is out of date.
  final int? head;

  /// Whether it offers Undo.
  final bool undo;
}

/// The notice each open event has to show. It belongs to the event, not to
/// the window, so it can neither follow the director into another event nor
/// act on one that has closed.
final _notices = Expando<ValueNotifier<_Notice?>>();
ValueNotifier<_Notice?> _noticeOf(TournamentController c) =>
    _notices[c] ??= ValueNotifier(null);

void _say(
  BuildContext context,
  TournamentController c,
  String message, {
  required bool undo,
}) {
  if (c.closed) return;
  // The work has gone on past an earlier problem, so its message leaves.
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  }
  _noticeOf(c).value = _Notice(message, c.graph.head, undo: undo);
}

/// Says something that needs no answer, where [showUndoNotice] says what
/// changed: the same notice, without Undo, for when nothing was saved.
void showNotice(
  BuildContext context,
  TournamentController controller,
  String message,
) => _say(context, controller, message, undo: false);

/// Says what just changed, with Undo, without stopping the work. It shows
/// in the workspace's [NoticeSlot], where it covers no control, and leaves by
/// itself: after a while, or as soon as a later change means Undo would
/// take back something else.
void showUndoNotice(
  BuildContext context,
  TournamentController controller,
  String message,
) => _say(context, controller, message, undo: true);

/// Where notices show: the right end of the status bar on every page, over
/// the file's path, so one coming or going moves nothing and covers no
/// control and no board.
class NoticeSlot extends StatefulWidget {
  const NoticeSlot({required this.controller, required this.onUndo, super.key});
  final TournamentController controller;

  /// Takes back the last change, as Undo in the top bar does.
  final VoidCallback onUndo;

  /// How tall a notice is: the status bar keeps as much.
  static double heightOf(BuildContext context) =>
      math.max(28, MediaQuery.textScalerOf(context).scale(22));

  /// How long a notice stays.
  static const stays = Duration(seconds: 10);

  @override
  State<NoticeSlot> createState() => _NoticeSlotState();
}

class _NoticeSlotState extends State<NoticeSlot> {
  late ValueNotifier<_Notice?> notice;
  Timer? timer;
  TournamentController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    listen();
  }

  void listen() {
    notice = _noticeOf(c)..addListener(changed);
    c.addListener(checkCurrent);
    startTimer();
  }

  void stop() {
    timer?.cancel();
    notice.removeListener(changed);
    c.removeListener(checkCurrent);
    notice.value = null;
  }

  @override
  void didUpdateWidget(NoticeSlot old) {
    super.didUpdateWidget(old);
    if (old.controller == c) return;
    timer?.cancel();
    notice
      ..removeListener(changed)
      ..value = null;
    old.controller.removeListener(checkCurrent);
    listen();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }

  void startTimer() {
    timer?.cancel();
    timer = notice.value == null ? null : Timer(NoticeSlot.stays, close);
  }

  void changed() {
    startTimer();
    if (mounted) setState(() {});
  }

  void close() => notice.value = null;

  /// Whether the event is still as the notice describes it.
  bool isCurrent(_Notice n) => !c.closed && c.graph.head == n.head;

  void checkCurrent() {
    final n = notice.value;
    if (n != null && !isCurrent(n)) close();
  }

  void undo(_Notice n) {
    close();
    if (isCurrent(n)) widget.onUndo();
  }

  @override
  Widget build(BuildContext context) {
    final n = notice.value;
    if (n == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const ValueKey('undo-notice'),
        height: NoticeSlot.heightOf(context),
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: colors.inverseSurface,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              // One line may not hold it all; hovering does.
              child: Tooltip(
                message: n.message,
                excludeFromSemantics: true,
                child: Text(
                  n.message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    color: colors.onInverseSurface,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (n.undo)
              TextButton(
                key: const ValueKey('undo-notice-undo'),
                onPressed: () => undo(n),
                style: TextButton.styleFrom(
                  // The notice is dark in both themes, so its blue is the light one.
                  foregroundColor:
                      Theme.of(context).brightness == Brightness.dark
                      ? colors.primary
                      : colors.inversePrimary,
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('Undo'),
              ),
            IconButton(
              key: const ValueKey('undo-notice-close'),
              tooltip: 'Dismiss',
              onPressed: close,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              padding: EdgeInsets.zero,
              color: colors.onInverseSurface,
              icon: const Icon(Icons.close, size: 16),
            ),
          ],
        ),
      ),
    );
  }
}

/// A practice copy looks different at a glance, so nobody runs the real
/// event in it by mistake.
class PracticeBanner extends StatelessWidget {
  const PracticeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Amber paper, unlike any other surface in the app; text at 7:1+.
    final background = dark ? const Color(0xff3d2e10) : const Color(0xfff8e4b8);
    final ink = dark ? const Color(0xfff6dfa9) : const Color(0xff4a3000);
    return Container(
      key: const ValueKey('practice-banner'),
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: pageGutter, vertical: 8),
      child: Row(
        children: [
          Icon(Icons.science_outlined, size: 18, color: ink),
          const SizedBox(width: 8),
          Text(
            'Practice copy',
            style: TextStyle(fontWeight: FontWeight.w600, color: ink),
          ),
          Flexible(
            child: Text(
              '  ·  Changes here don’t touch a real event.',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the pairings just created want the director to check, kept until
/// dismissed.
class PostNotes extends StatelessWidget {
  const PostNotes({required this.notes, required this.onDismiss, super.key});
  final List<String> notes;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('post-notes'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Icon(
              Icons.info_outline,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          // Many notes scroll within the card rather than run off screen.
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final note in notes)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(note),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

/// Something wrong with the event's file or its backup, and what can be done
/// about it.
typedef StatusWarning = ({
  String text,
  List<({String label, VoidCallback run})> actions,
});

/// What is safe: when the file was last saved, when it was last backed up,
/// and where it lives. What is not safe stands here too, in the error colour,
/// for as long as it lasts: it moves nothing on the page.
/// Backups open from here. A direct print says here
/// where it is going and when it has gone.
class WorkspaceStatusBar extends StatelessWidget {
  const WorkspaceStatusBar({
    required this.savedAt,
    required this.backup,
    required this.path,
    required this.onBackups,
    required this.workspaceStateFailed,
    required this.onRetryWorkspaceState,
    this.moved,
    this.moveBack,
    this.onMoveBack,
    this.saved = true,
    this.warning,
    this.warningFocus,
    this.saving = false,
    this.printing,
    this.printingNow = false,
    this.notice = const SizedBox.shrink(),
    super.key,
  });

  /// False when the event's file has gone from where it was opened: "Event
  /// saved" would no longer be true, and [warning] says why.
  final bool saved;
  final StatusWarning? warning;

  /// Puts the cursor on the last of [warning]'s buttons.
  final FocusNode? warningFocus;

  /// While the last change is still on its way to where it is kept, as in
  /// the browser: "Event saved" would not be true yet.
  final bool saving;

  /// A direct print's progress, such as "Sending to Club printer…", read
  /// out as it changes; null when there is nothing to say.
  final String? printing;

  /// Whether that print is still on its way.
  final bool printingNow;

  /// After Undo, Redo or Restore: what it did, in the director's words.
  final String? moved;

  /// The opposite move's label and action, such as Redo.
  final String? moveBack;
  final VoidCallback? onMoveBack;

  /// When the event was last saved, as History writes it; null if unknown.
  final String? savedAt;

  /// The backup button's label.
  final String backup;

  /// Where the event file is.
  final String path;
  final VoidCallback onBackups;

  /// Says what just changed, at the right: [NoticeSlot]. It takes its room
  /// from [path], never from what is safe or from a button.
  final Widget notice;

  /// Whether a draft or workspace setting could not be written.
  final bool workspaceStateFailed;
  final VoidCallback onRetryWorkspaceState;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // Times and counts in even-width digits, so a new save time does not
    // nudge what follows.
    final style = TextStyle(
      fontSize: 12,
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Container(
      key: const ValueKey('status-bar'),
      padding: const EdgeInsets.symmetric(horizontal: pageGutter, vertical: 2),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SizedBox(
        height: NoticeSlot.heightOf(context),
        child: LayoutBuilder(
          builder: (context, bar) => Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) =>
                      _facts(context, colors, style, box.maxWidth),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(120, bar.maxWidth - _kept(context, style)),
                ),
                child: notice,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _between = '  ·  ';

  String get _savedText =>
      savedAt == null ? 'Event saved' : 'Event saved $savedAt';

  static const _unsaved = 'Draft or workspace state not saved';

  /// The room a notice leaves: for everything but [path].
  double _kept(BuildContext context, TextStyle style) {
    double words(String text) => textWidth(context, text, style);
    double button(String text) =>
        textWidth(context, text, buttonTextOf(12)) + 8;
    return 18 +
        words(_savedText) +
        words(_between) +
        button(backup) +
        (warning == null
            ? 0
            : words(_between) + _warningWidth(context, warning!)) +
        (moved == null
            ? 0
            : words(_between) + words(moved!) + button(moveBack ?? '')) +
        (printing == null ? 0 : words(_between) + 18 + words(printing!)) +
        (workspaceStateFailed
            ? words(_between) + words(_unsaved) + button('Retry')
            : 0) +
        12;
  }

  static const _warningStyle = TextStyle(
    fontSize: 12,
    height: 1.2,
    fontWeight: FontWeight.w600,
  );

  /// The least a warning's words are left; hovering shows them all.
  static const _warningWords = 130.0;

  /// The room [w] takes with its words cut to [_warningWords].
  static double _warningWidth(BuildContext context, StatusWarning w) =>
      8 +
      18 +
      MediaQuery.textScalerOf(context).scale(_warningWords) +
      w.actions.fold(
        4.0,
        (sum, a) => sum + textWidth(context, a.label, buttonTextOf(12)) + 22,
      );

  static WidgetStateProperty<Color> _ifFocused(Color focused, Color rest) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused) ? focused : rest,
      );

  /// [w] on one line, its words in at most [room].
  Widget _warning(
    BuildContext context,
    ColorScheme colors,
    StatusWarning w,
    double room,
  ) => Semantics(
    container: true,
    liveRegion: true,
    child: Container(
      key: const ValueKey('status-warning'),
      height: NoticeSlot.heightOf(context),
      padding: const EdgeInsets.only(left: 8, right: 4),
      decoration: BoxDecoration(
        color: colors.error,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.warning_amber, size: 14, color: colors.onError),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room),
            child: Tooltip(
              message: w.text,
              excludeFromSemantics: true,
              child: Text(
                w.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _warningStyle.copyWith(color: colors.onError),
              ),
            ),
          ),
          for (final a in w.actions)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: OutlinedButton(
                onPressed: a.run,
                focusNode: a == w.actions.last ? warningFocus : null,
                style:
                    OutlinedButton.styleFrom(
                      side: BorderSide(color: colors.onError),
                      minimumSize: const Size(0, 22),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: buttonTextOf(12),
                    ).copyWith(
                      // The page's focus ring is lost on red: the button
                      // with the cursor is filled instead.
                      foregroundColor: _ifFocused(colors.error, colors.onError),
                      backgroundColor: _ifFocused(colors.onError, colors.error),
                    ),
                child: Text(a.label),
              ),
            ),
        ],
      ),
    ),
  );

  /// What is safe, then what is not, then what just happened, then where the
  /// file is. A warning's words get the [room] the rest leaves.
  Widget _facts(
    BuildContext context,
    ColorScheme colors,
    TextStyle style,
    double room,
  ) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        Icon(
          !saved
              ? Icons.warning_amber
              : saving
              ? Icons.hourglass_empty
              : Icons.check,
          size: 14,
          color: saved ? colors.onSurfaceVariant : colors.error,
        ),
        const SizedBox(width: 4),
        if (!saved)
          // In the room of the words it replaces.
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: textWidth(context, _savedText, style),
            ),
            child: Text(
              'Not saved',
              key: const ValueKey('status-saved'),
              style: style.copyWith(color: colors.error),
            ),
          )
        else
          // "Saving…" takes the room of the words that replace it.
          Stack(
            children: [
              Visibility(
                visible: !saving,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Text(
                  _savedText,
                  key: const ValueKey('status-saved'),
                  style: style,
                ),
              ),
              if (saving)
                Text(
                  'Saving…',
                  key: const ValueKey('status-saving'),
                  style: style,
                ),
            ],
          ),
        ExcludeSemantics(child: Text(_between, style: style)),
        TextButton(
          key: const ValueKey('status-backup'),
          onPressed: onBackups,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 24),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            textStyle: buttonTextOf(12),
          ),
          child: Text(backup),
        ),
        // What comes and goes sits after Event saved and Backup, so
        // they never shift sideways; only the path at the end moves.
        if (warning case final w?) ...[
          ExcludeSemantics(child: Text(_between, style: style)),
          _warning(
            context,
            colors,
            w,
            MediaQuery.textScalerOf(context).scale(_warningWords) +
                math.max(0, room - _kept(context, style)),
          ),
        ],
        if (moved != null) ...[
          ExcludeSemantics(child: Text(_between, style: style)),
          Text(moved!, key: const ValueKey('status-moved'), style: style),
          if (moveBack != null && onMoveBack != null)
            TextButton(
              key: const ValueKey('status-move-back'),
              onPressed: onMoveBack,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 24),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                textStyle: buttonTextOf(12),
              ),
              child: Text(moveBack!),
            ),
        ],
        // Always here, so a screen reader hears each change; it takes
        // no room while there is nothing to say.
        Semantics(
          key: const ValueKey('status-print'),
          container: true,
          liveRegion: true,
          child: printing == null
              ? const SizedBox.shrink()
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(child: Text(_between, style: style)),
                    Icon(
                      printingNow ? Icons.print_outlined : Icons.check,
                      size: 14,
                      color: colors.onSurface,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      printing!,
                      style: style.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
        ),
        if (workspaceStateFailed) ...[
          ExcludeSemantics(child: Text(_between, style: style)),
          Text(_unsaved, style: style.copyWith(color: colors.error)),
          TextButton(
            onPressed: onRetryWorkspaceState,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 24),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              textStyle: buttonTextOf(12),
            ),
            child: const Text('Retry'),
          ),
        ],
        ExcludeSemantics(child: Text(_between, style: style)),
        Text(path, overflow: TextOverflow.ellipsis, style: style),
      ],
    ),
  );
}
