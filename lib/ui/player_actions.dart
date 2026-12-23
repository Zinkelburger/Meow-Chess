import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/eligibility.dart';
import '../domain/model.dart';
import '../domain/pairing.dart' show unplayedRounds;
import '../domain/section_placement.dart';
import 'pane_controls.dart';
import 'dialogs.dart';
import 'membership_style.dart' show attentionColor;
import 'panels.dart';
import 'player_format.dart';
import 'side_panel.dart';
import 'select.dart';
import 'workspace_status.dart' show showUndoNotice;

/// What a player's status button does. Before their section is paired a
/// player is removed from the event; once it is paired they withdraw.
/// Unpairing the section brings Remove back.
///
/// Reinstated after the round was paired, a player waits for the next one;
/// while nobody has started it, [unpairReinstate] takes it back so that it
/// is paired again with them in it.
enum StatusAction { remove, withdraw, reinstate, unpairReinstate }

/// Shows a finished change with Undo, where the host has a place for it.
typedef ActionDone = void Function(String title, String message);

/// The status buttons for [ids], in the order they appear: one of Remove
/// or Withdraw, and Reinstate once every one of them is withdrawn.
List<StatusAction> statusActions(Event e, Iterable<String> ids) {
  final all = ids.toList();
  if (all.isEmpty) return const [];
  final withdrawn = all.every((id) => e.player(id).withdrawn);
  return [
    if (all.every((id) => removeBlocker(e, id) == null))
      StatusAction.remove
    else if (!withdrawn)
      StatusAction.withdraw,
    if (withdrawn) StatusAction.reinstate,
    if (withdrawn &&
        all.length == 1 &&
        _leftOut(e, all.single) &&
        unstartedRound(e, all.single) != null)
      StatusAction.unpairReinstate,
  ];
}

/// Whether the latest round of [id]'s section was paired without them
/// because they had withdrawn.
bool _leftOut(Event e, String id) =>
    e
        .sectionOf(id)
        ?.rounds
        .lastOrNull
        ?.byes
        .any((b) => b.player == id && b.reason == 'Withdrawn') ??
    false;

/// The round [id] plays from once reinstated, when the latest one was paired
/// without them; null when there is none to say.
int? _playsFrom(Event e, String id) {
  final s = e.sectionOf(id);
  return s != null && _leftOut(e, id) && s.rounds.length < s.plannedRounds
      ? s.rounds.length + 1
      : null;
}

/// The latest round of [id]'s section, a Swiss, when it is paired and nobody
/// has started it, so it can be unpaired and paired again.
int? unstartedRound(Event e, String id) {
  final s = e.sectionOf(id);
  return s != null && _pairsByRound(s) && unplayedRounds(s) > 0
      ? s.rounds.length
      : null;
}

bool _pairsByRound(Section s) => s.format == Format.swiss && !s.sideGames;

String statusLabel(Event e, StatusAction action, List<String> ids) {
  final one = ids.length == 1;
  return switch (action) {
    StatusAction.remove =>
      one ? 'Remove from event' : 'Remove ${ids.length} players',
    StatusAction.withdraw =>
      one
          ? ['Withdraw', ?withdrawAfter(e, ids.single)].join(' ')
          : 'Withdraw ${ids.length} players',
    StatusAction.reinstate =>
      !one
          ? 'Reinstate ${ids.length} players'
          : switch (_playsFrom(e, ids.single)) {
              final round? => 'Reinstate from round $round',
              null => 'Reinstate',
            },
    StatusAction.unpairReinstate =>
      'Unpair round ${unstartedRound(e, ids.single)} and reinstate',
  };
}

/// Applies [action] to [ids] as one undoable change and says what happened.
({String title, String message}) applyStatus(
  TournamentController c,
  StatusAction action,
  List<String> ids,
) {
  final e = c.event!, one = ids.length == 1;
  final who = one ? e.player(ids.single).name : '${ids.length} players';
  final sections = {for (final id in ids) ?e.sectionOf(id)?.id};
  switch (action) {
    case StatusAction.remove:
      c.removePlayers(ids);
      return (
        title: one ? 'Player removed' : 'Players removed',
        message: [
          'Removed $who from the event.',
          ?rosterNote(c.event!, sections, before: e),
        ].join(' '),
      );
    case StatusAction.withdraw:
      c.setWithdrawn(ids, true);
      return (
        title: one ? 'Player withdrawn' : 'Players withdrawn',
        message: ['Withdrew $who.', ?pairingsResetNote(e, c.event!)].join(' '),
      );
    case StatusAction.reinstate:
      c.setWithdrawn(ids, false);
      return (
        title: one ? 'Player reinstated' : 'Players reinstated',
        message: [
          'Reinstated $who.',
          if (one)
            if (_playsFrom(e, ids.single) case final round?)
              'They play from round $round.',
          ?pairingsResetNote(e, c.event!),
          ?boardsNote(e, c.event!),
        ].join(' '),
      );
    case StatusAction.unpairReinstate:
      c.unpairAndReinstate(ids.single);
      return (
        title: 'Player reinstated',
        message: [
          'Reinstated $who.',
          ?unpairedNote(e, c.event!),
          ?boardsNote(e, c.event!),
        ].join(' '),
      );
  }
}

/// Which of [ids] are rated outside what [s] takes, and what that is; null
/// when none is. Said beside a move, which it never holds back.
String? outsideRatingNote(Event e, Iterable<String> ids, Section s) {
  final outside = [
    for (final id in ids)
      if (eligibilityProblem(e, e.player(id), s) != null)
        '${e.player(id).name} (${ratingText(e.player(id).rating)})',
  ];
  if (outside.isEmpty) return null;
  final named = outside.length > 6
      ? [...outside.take(5), 'and ${outside.length - 5} more']
      : outside;
  return '${eligibilityRule(e, s)} Outside that: ${named.join('; ')}.';
}

/// What one more player does to the quad [s], said before it is done; null
/// when it is not a full quad waiting to be paired.
String? fifthPlayerNote(Section s) =>
    s.format == Format.quad && s.rounds.isEmpty && s.players.length == 4
    ? '${s.name} is full. With a fifth player it is paired as a small Swiss '
          'and its quad pairings are dropped'
          '${s.quadPairings.isEmpty ? '' : ', edits included'}.'
    : null;

/// What a roster change did to the sections it touched, so the TD reads it
/// beside the change that caused it: unpaired quads among [sectionIds] that
/// no longer have four players and, given the event [before] the change,
/// hand-edited quad pairings it reset.
String? rosterNote(Event e, Set<String> sectionIds, {Event? before}) {
  final sizes = [
    for (final s in e.sections)
      if (sectionIds.contains(s.id) &&
          s.format == Format.quad &&
          s.rounds.isEmpty &&
          s.players.isNotEmpty &&
          s.players.length != 4)
        '${s.name} now has ${s.players.length} '
            '${s.players.length == 1 ? 'player' : 'players'}.',
  ];
  final notes = [
    ...sizes,
    if (sizes.isNotEmpty) 'A quad needs four.',
    if (before != null) ?pairingsResetNote(before, e),
    if (before != null) ?unpairedNote(before, e),
    if (before != null) ?boardsNote(before, e),
  ];
  return notes.isEmpty ? null : notes.join(' ');
}

/// Names the sections whose hand-edited quad pairings a change cleared:
/// they had some [before] it and have none [after]. A manual quad schedule
/// names roster slots, so a change of roster starts it over.
String? pairingsResetNote(Event before, Event after) {
  final names = [
    for (final was in before.sections)
      if (was.quadPairings.isNotEmpty)
        for (final now in after.sections)
          if (now.id == was.id && now.quadPairings.isEmpty) now.name,
  ];
  if (names.isEmpty) return null;
  final listed = names.length == 1
      ? names.single
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';
  return 'The hand-edited pairings for $listed were reset.';
}

/// Says where a section that players have already looked for is playing, once
/// a change has moved it to other boards. One that has finished needs none.
String? boardsNote(Event before, Event after) {
  final moved = [
    for (final was in before.sections)
      for (final now in after.sections)
        if (now.id == was.id &&
            was.rounds.isNotEmpty &&
            !now.finished &&
            now.boardStart != was.boardStart)
          '${now.name} is now on ${boardRange(now, out: after.withdrawnIds)}.',
  ];
  return moved.isEmpty ? null : moved.join(' ');
}

/// Names the rounds a change took back: paired [before] it and not [after],
/// so the sections need their pairings created again.
String? unpairedNote(Event before, Event after) {
  final rounds = [
    for (final was in before.sections)
      for (final now in after.sections)
        if (now.id == was.id && now.rounds.length < was.rounds.length)
          '${now.name} round ${was.rounds.length}',
  ];
  return rounds.isEmpty
      ? null
      : '${nameList(rounds)} ${rounds.length == 1 ? 'is' : 'are'} no longer '
            'paired: create pairings again.';
}

/// What moving [playerId] did, for the notice that offers Undo: where they
/// went or whom they changed places with, then [rosterNote] for the sections
/// involved. [before] is the event as it was.
String moveNotice(
  Event before,
  Event after,
  String playerId, {
  required String target,
  String? swapWith,
}) {
  final name = after.player(playerId).name;
  final to = after.sections.where((s) => s.id == target).firstOrNull;
  return [
    swapWith != null
        ? '$name and ${after.player(swapWith).name} changed places.'
        : 'Moved $name to ${to?.name ?? 'the section'}.',
    ?rosterNote(after, {
      ?before.sectionOf(playerId)?.id,
      target,
    }, before: before),
  ].join(' ');
}

/// A swap keeps a quad or round robin at full size. Between two Swiss
/// sections a move does the same job, so swaps are only offered when a
/// fixed-size section is involved and neither side has been paired.
bool swapAllowed(Section a, Section b) =>
    a.id != b.id &&
    a.rounds.isEmpty &&
    b.rounds.isEmpty &&
    (a.format != Format.swiss || b.format != Format.swiss);

/// Players in [s] who could exchange places with a mover.
List<Player> swapCandidates(Event e, Section s) => [
  for (final id in s.players)
    if (!e.player(id).withdrawn) e.player(id),
];

/// Whether a move from [from] to [to] must exchange places with someone,
/// so every quad keeps four players. Round robins may swap but need not.
bool swapNeeded(Event e, Section? from, Section to) {
  if (from == null || !swapAllowed(from, to)) return false;
  final others = swapCandidates(e, to).length;
  if (others == 0) return false;
  // A quad that is not four already is put right by a plain move out.
  if (from.format == Format.quad && swapCandidates(e, from).length == 4) {
    return true;
  }
  return to.format == Format.quad && others >= 4;
}

/// Rounds of [p]'s section that are not yet paired, where a bye can still
/// be requested.
List<int> openRounds(Event e, Player p) {
  final s = e.sectionOf(p.id);
  final planned =
      s?.plannedRounds ??
      e.sections.fold<int>(
        0,
        (n, x) => x.plannedRounds > n ? x.plannedRounds : n,
      );
  return [for (var r = (s?.rounds.length ?? 0) + 1; r <= planned; r++) r];
}

/// Whether [p]'s card has a Byes group: always in a Swiss, where it says so
/// once no bye can be given any more.
bool showsByes(Event e, Player p) {
  final s = e.sectionOf(p.id);
  return !p.withdrawn &&
      (openRounds(e, p).isNotEmpty || (s != null && _pairsByRound(s)));
}

/// Opens a row's context menu from the keyboard (Menu key or Shift+F10),
/// anchored under the row, so the menu is not mouse-only.
class ContextMenuKeys extends StatelessWidget {
  const ContextMenuKeys({required this.onMenu, required this.child, super.key});
  final ValueChanged<Offset> onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void open() {
      final box = context.findRenderObject() as RenderBox?;
      onMenu(
        box == null
            ? Offset.zero
            : box.localToGlobal(Offset(24, box.size.height)),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.contextMenu): open,
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): open,
      },
      child: child,
    );
  }
}

/// Context menus appear and disappear immediately, at the pointer.
Future<T?> contextMenu<T>(
  BuildContext context,
  Offset position,
  List<PopupMenuEntry<T>> items,
) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromSize(
      overlay.globalToLocal(position) & Size.zero,
      overlay.size,
    ),
    popUpAnimationStyle: AnimationStyle.noAnimation,
    // As tall as the rows of the app's other menus.
    items: [
      for (final item in items)
        switch (item) {
          PopupMenuItem<T>() => PopupMenuItem<T>(
            key: item.key,
            value: item.value,
            enabled: item.enabled,
            onTap: item.onTap,
            height: 32,
            child: item.child,
          ),
          PopupMenuDivider() => const PopupMenuDivider(height: 9),
          _ => item,
        },
    ],
  );
}

/// A player's row menu. Right-clicking one of several ticked players acts
/// on all of them ([group]); otherwise it acts on [playerId] alone. The host
/// applies status changes through [onStatus] so it can confirm them; without
/// it they apply here and the notice says so, with Undo.
Future<void> showPlayerMenu(
  BuildContext context,
  TournamentController c,
  String playerId,
  Offset position, {
  ValueChanged<String>? onByes,
  Set<String> group = const {},
  ValueChanged<String>? onMoveGroup,
  void Function(StatusAction action, List<String> ids)? onStatus,
}) async {
  final e = c.event!, p = e.player(playerId);
  final ids = group.length > 1 && group.contains(playerId)
      ? group.toList()
      : [playerId];
  final many = ids.length > 1;
  final byes = !many && onByes != null && showsByes(e, p);
  final destinations = [
    for (final s in e.sections)
      if (!ids.every(s.players.contains)) s,
  ];
  final muted = TextStyle(
    fontSize: 13,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
  final action = await contextMenu<Object>(context, position, [
    if (byes) const PopupMenuItem(value: 'byes', child: Text('Byes…')),
    if (!many)
      const PopupMenuItem(value: 'move', child: Text('Move…'))
    else if (onMoveGroup != null && destinations.isNotEmpty) ...[
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text('Move ${ids.length} players to', style: muted),
      ),
      for (final s in destinations)
        PopupMenuItem(
          value: ('move-to', s.id),
          height: 36,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text(s.name),
          ),
        ),
      const PopupMenuDivider(),
    ],
    for (final a in statusActions(e, ids))
      PopupMenuItem(value: a, child: Text(statusLabel(e, a, ids))),
  ]);
  if (!context.mounted) return;
  switch (action) {
    case 'byes':
      onByes!(playerId);
    case 'move':
      showMovePlayer(context, c, playerId: playerId);
    case ('move-to', final String sectionId):
      onMoveGroup!(sectionId);
    case final StatusAction a:
      if (onStatus != null) {
        onStatus(a, ids);
        return;
      }
      try {
        final done = applyStatus(c, a, ids);
        showUndoNotice(context, c, done.message);
      } catch (error) {
        showFailure(context, error);
      }
  }
}

void showMovePlayer(
  BuildContext context,
  TournamentController c, {
  String? playerId,
  String? sectionId,
}) {
  final dock = Dock.maybeOf(context);
  if (dock == null) return;
  dock.show(
    ('move-player', playerId, sectionId),
    MovePlayerPanel(
      key: UniqueKey(),
      controller: c,
      playerId: playerId,
      sectionId: sectionId,
      onClose: dock.close,
    ),
  );
}

class MovePlayerPanel extends StatefulWidget {
  const MovePlayerPanel({
    required this.controller,
    required this.onClose,
    this.playerId,
    this.sectionId,
    super.key,
  });
  final TournamentController controller;
  final String? playerId, sectionId;
  final VoidCallback onClose;
  @override
  State<MovePlayerPanel> createState() => _MovePlayerPanelState();
}

class _MovePlayerPanelState extends State<MovePlayerPanel> {
  late String? player = widget.playerId;
  String? target, swapWith, error;
  late int revision = widget.controller.event!.revision;
  final reason = TextEditingController();

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  void apply() {
    final c = widget.controller;
    try {
      if (revision != c.event!.revision) {
        setState(() {
          revision = c.event!.revision;
          target = null;
          swapWith = null;
          error = 'The event changed. Review the players and choose again.';
        });
        return;
      }
      final before = c.event!;
      swapWith != null
          ? c.swapPlayers(player!, swapWith!, revision)
          : c.movePlayers(
              [player!],
              target!,
              reason: moveReasonOf(reason.text),
              unpair: true,
            );
      showUndoNotice(
        context,
        c,
        moveNotice(
          before,
          c.event!,
          player!,
          target: target!,
          swapWith: swapWith,
        ),
      );
      widget.onClose();
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.controller.event!;
    final players = e.players
        .where(
          (p) =>
              widget.sectionId == null ||
              e.sectionOf(p.id)?.id == widget.sectionId,
        )
        .toList();
    if (!players.any((p) => p.id == player)) player = null;
    final move = player == null
        ? null
        : MoveFields(
            event: e,
            playerId: player!,
            target: target,
            swapWith: swapWith,
            reason: reason,
            onTarget: (v) => setState(() {
              target = v;
              swapWith = null;
              error = null;
            }),
            onSwap: (v) => setState(() => swapWith = v),
            onSubmit: apply,
          );
    return SidePanel(
      title: 'Move player',
      onClose: widget.onClose,
      children: [
        PlainSelect<String?>(
          key: ValueKey(('operation-player', player)),
          value: player,
          label: 'Player',
          options: [for (final p in players) SelectOption(p.id, p.name)],
          onChanged: (v) => setState(() {
            player = v;
            target = null;
            swapWith = null;
            error = null;
          }),
        ),
        const SizedBox(height: 12),
        ?move,
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('apply-player-operation'),
            onPressed: move?.ready ?? false ? apply : null,
            child: Text(move?.actionLabel ?? 'Move'),
          ),
        ),
      ],
    );
  }
}

/// Where a player moves, and in a quad who takes their place. One action,
/// Move, covers both: a quad always keeps four players, so a move in or out
/// of a full quad asks who exchanges places.
class MoveFields extends StatelessWidget {
  const MoveFields({
    required this.event,
    required this.playerId,
    required this.target,
    required this.swapWith,
    required this.reason,
    required this.onTarget,
    required this.onSwap,
    required this.onSubmit,
    super.key,
  });
  final Event event;
  final String playerId;
  final String? target, swapWith;
  final TextEditingController reason;
  final ValueChanged<String?> onTarget, onSwap;
  final VoidCallback onSubmit;

  Section? get from => event.sectionOf(playerId);
  Section? get to => event.sections.where((s) => s.id == target).firstOrNull;
  bool get swapping => from != null && to != null && swapAllowed(from!, to!);
  bool get needed => to != null && swapNeeded(event, from, to!);
  bool get ready =>
      to != null && check!.problem == null && (!needed || swapWith != null);

  /// What holds the move up, and what it unpairs; null until a section is
  /// chosen.
  MoveCheck? get check =>
      target == null ? null : MoveCheck(event, [playerId], target!);

  /// The button's words, so what it takes back is never a surprise.
  String get actionLabel =>
      check?.unstarted.isNotEmpty ?? false ? 'Unpair and move' : 'Move';

  @override
  Widget build(BuildContext context) {
    final destinations = [
      for (final s in event.sections)
        if (s.id != from?.id) s,
    ];
    if (destinations.isEmpty) {
      return const Text('Create another section to move this player.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlainSelect<String?>(
          key: ValueKey(('move-target', playerId, target)),
          value: target,
          label: 'Move to',
          options: [for (final s in destinations) SelectOption(s.id, s.name)],
          onChanged: onTarget,
        ),
        if (to case final s?)
          if (eligibilityProblem(event, event.player(playerId), s)
              case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                problem,
                key: const ValueKey('move-range'),
                style: TextStyle(
                  fontSize: 13,
                  color: attentionColor(Theme.of(context).colorScheme),
                ),
              ),
            ),
        if (check case final check?) ...[
          if (check.problem ?? check.unpairNotice case final note?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                note,
                key: ValueKey(
                  check.problem == null ? 'move-unpairs' : 'move-blocked',
                ),
                style: TextStyle(
                  fontSize: 13,
                  color: check.problem == null
                      ? attentionColor(Theme.of(context).colorScheme)
                      : Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
        if (swapping) ...[
          const SizedBox(height: 12),
          PlainSelect<String?>(
            key: ValueKey(('move-swap', playerId, target, swapWith)),
            value: swapWith ?? (needed ? null : ''),
            label: 'Swap with',
            options: [
              if (!needed) const SelectOption('', 'No one'),
              for (final p in swapCandidates(event, to!))
                if (p.id != playerId)
                  SelectOption(p.id, '${p.name} · ${ratingText(p.rating)}'),
            ],
            onChanged: (v) => onSwap(v == '' ? null : v),
          ),
        ],
        // Rounds have been played, so the move goes on record.
        if (check case final check?
            when check.needsReason && check.problem == null) ...[
          const SizedBox(height: 12),
          MoveReasonField(
            key: ValueKey(('move-reason-for', target)),
            controller: reason,
            onSubmitted: () => ready ? onSubmit() : null,
          ),
        ],
      ],
    );
  }
}

/// Why players move once rounds have been played, with the cursor in it as
/// it appears. It may stay empty ([moveReasonOf]).
class MoveReasonField extends StatefulWidget {
  const MoveReasonField({
    required this.controller,
    required this.onSubmitted,
    super.key,
  });
  final TextEditingController controller;
  final VoidCallback onSubmitted;

  @override
  State<MoveReasonField> createState() => _MoveReasonFieldState();
}

class _MoveReasonFieldState extends State<MoveReasonField> {
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // The list the section was chosen from takes the cursor as it closes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('move-reason'),
    controller: widget.controller,
    focusNode: focus,
    decoration: const InputDecoration(labelText: 'Reason (optional)'),
    onEditingComplete: keepCursor,
    onSubmitted: (_) => widget.onSubmitted(),
  );
}

/// The reason a move goes on record with: [typed], or that it was one.
String moveReasonOf(String typed) =>
    typed.trim().isEmpty ? 'Moved between sections' : typed.trim();

/// When a withdrawal takes effect, in words: after the latest paired
/// round, or null before play or once every round is paired.
String? withdrawAfter(Event e, String playerId) {
  final s = e.sectionOf(playerId);
  if (s == null || s.rounds.isEmpty || s.rounds.length >= s.plannedRounds) {
    return null;
  }
  return 'after round ${s.rounds.length}';
}
