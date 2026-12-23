import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/eligibility.dart';
import '../domain/model.dart';
import '../domain/pairing.dart';
import '../domain/section_placement.dart' show movedOut;
import 'membership_style.dart' show attentionColor;
import 'notes_panel.dart' show waitingNotes;
import 'pane_controls.dart' show textWidth;
import 'theme.dart' show buttonTextOf, controlHeight;

enum TaskView { players, results, reports }

/// The page tabs in the top bar: Players, Pairings and Export.
class PageTabs extends StatelessWidget {
  const PageTabs({required this.view, required this.onGo, super.key});
  final TaskView view;
  final ValueChanged<TaskView> onGo;

  static const _names = {
    TaskView.players: 'Players',
    TaskView.results: 'Pairings',
    TaskView.reports: 'Export',
  };
  static const _gap = 4.0;

  /// The room the tabs take.
  static double widthOf(BuildContext context) =>
      _names.values.fold(0.0, (w, name) {
        return w + textWidth(context, name, buttonTextOf(14)).ceil() + 24;
      }) +
      _gap * (_names.length - 1);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _gap,
      children: [
        for (final MapEntry(key: task, value: name) in _names.entries)
          // One node: the page's name and whether it is the one shown.
          MergeSemantics(
            child: Semantics(
              selected: view == task,
              child: TextButton(
                key: ValueKey('page-${task.name}'),
                onPressed: () => onGo(task),
                style: TextButton.styleFrom(
                  backgroundColor: view == task ? colors.onSurface : null,
                  foregroundColor: view == task
                      ? colors.surface
                      : colors.onSurface,
                  minimumSize: const Size(0, 32),
                  // What [widthOf] measures.
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: buttonTextOf(14),
                ),
                child: Text(name),
              ),
            ),
          ),
      ],
    );
  }
}

/// What Create pairings would do: its [label], [why] it is held back,
/// whether every round has been played ([complete]), and whether a section
/// in scope still needs its rounds set ([setUp]). [caution] is said with a
/// warning mark beside the button, never instead of it: registration notes
/// nobody has dealt with, or the sections about to be paired for round 1 with
/// too few players ([tooFewPlayers]).
typedef PostState = ({
  String? label,
  String? why,
  bool complete,
  bool setUp,
  ({String text, List<Section> sections})? caution,
});

/// What [PairingControl] shows for one choice of section.
enum PairingOffer {
  /// Nothing: a fixed quad schedule, a ladder, or All sections with nothing
  /// to pair and nothing to explain.
  none,

  /// "Pair a side game" for a side-games section.
  sideGame,

  /// Every round of the event is played: "Finish & export".
  eventComplete,

  /// The chosen section has played all its rounds; others have not.
  sectionComplete,

  /// The Create pairings button, why it is held back, or both.
  pairings,
}

/// What the Pairings page offers for [section] (null for every section), and
/// the [postState] behind a [PairingOffer.pairings] or
/// [PairingOffer.sectionComplete] answer. [pairingEvent] is [event] as the
/// pairer sees it, with any temporary pairing assumptions applied.
({PairingOffer offer, PostState? state}) pairingOffer(
  Event event,
  Event pairingEvent,
  Section? section,
) {
  if (section?.sideGames == true) {
    return (offer: PairingOffer.sideGame, state: null);
  }
  // A ladder has no rounds to pair and no last one: it neither asks for
  // pairings nor counts as played out.
  if (section?.format == Format.ladder) {
    return (offer: PairingOffer.none, state: null);
  }
  if (event.sections.any((s) => s.format == Format.ladder)) {
    Event withoutLadders(Event e) => e.copy(
      sections: [
        for (final s in e.sections)
          if (s.format != Format.ladder) s,
      ],
    );
    event = withoutLadders(event);
    pairingEvent = withoutLadders(pairingEvent);
    if (event.sections.every((s) => s.sideGames)) {
      return (offer: PairingOffer.none, state: null);
    }
  }
  // Completion includes fixed quad schedules even though they need no
  // button. A finished Swiss must not hide an unfinished quad in this event.
  final overall = postState(pairingEvent, null);
  if (overall.complete) return (offer: PairingOffer.eventComplete, state: null);
  if (section != null) {
    if (hasFixedQuadSchedule(section)) {
      return (offer: PairingOffer.none, state: null);
    }
    final state = postState(event, section);
    return (
      offer: state.complete
          ? PairingOffer.sectionComplete
          : state.label == null && state.why == null
          ? PairingOffer.none
          : PairingOffer.pairings,
      state: state,
    );
  }
  final needingPairings = event.sections
      .where((s) => !hasFixedQuadSchedule(s))
      .toList();
  if (needingPairings.isEmpty) return (offer: PairingOffer.none, state: null);
  final state = postState(event.copy(sections: needingPairings), null);
  // With every section chosen too, why nothing can be paired is said: its
  // place is kept, and an empty one says nothing about what comes next.
  if (state.complete || (state.label == null && state.why == null)) {
    return (offer: PairingOffer.none, state: null);
  }
  return (offer: PairingOffer.pairings, state: state);
}

/// Whether round 1 of [section] (of any section, when null) can be paired:
/// the step that follows making a section, so Players offers it too.
bool firstRoundReady(Event event, Event pairingEvent, Section? section) =>
    pairingOffer(event, pairingEvent, section).state?.label != null &&
    [
      ...section == null ? event.sections : [section],
    ].any(
      (s) =>
          s.rounds.isEmpty &&
          s.players.isNotEmpty &&
          !s.roundsUnset &&
          !s.sideGames &&
          s.format != Format.ladder &&
          !hasFixedQuadSchedule(s),
    );

/// The Create pairings button, labelled with what it will pair: the chosen
/// section's next round, or every ready section's with All sections chosen.
/// When nothing can be paired it says why, and once every round is played
/// it gives way to the event-complete state.
class PairingControl extends StatelessWidget {
  const PairingControl({
    required this.event,
    required this.pairingEvent,
    required this.section,
    required this.pairing,
    required this.onPair,
    required this.onPairSideGame,
    required this.onFinish,
    required this.onSetUp,
    required this.onShowMissing,
    required this.onCombine,
    super.key,
  });

  /// The event as shown, and as the pairer sees it (with any temporary
  /// pairing assumptions applied).
  final Event event, pairingEvent;

  /// The section shown, or null for every section.
  final Section? section;

  /// Whether pairings are being created now.
  final bool pairing;
  final VoidCallback onPair, onFinish;

  /// Opens Set up, where a section's rounds are set.
  final VoidCallback onSetUp;

  /// Goes to the boards the next round waits for.
  final VoidCallback onShowMissing;

  /// Opens Combine with the sections of these IDs ticked.
  final ValueChanged<List<String>> onCombine;
  final ValueChanged<String> onPairSideGame;

  @override
  Widget build(BuildContext context) {
    final section = this.section;
    final colors = Theme.of(context).colorScheme;
    final (:offer, :state) = pairingOffer(event, pairingEvent, section);
    final muted = TextStyle(
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    switch (offer) {
      case PairingOffer.none:
        return const SizedBox.shrink();
      case PairingOffer.sideGame:
        return FilledButton.icon(
          key: const ValueKey('pair-side-game'),
          onPressed: () => onPairSideGame(section!.id),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Pair a side game'),
        );
      case PairingOffer.eventComplete:
        return LayoutBuilder(
          key: const ValueKey('event-complete'),
          builder: (context, box) {
            const words = 'All rounds played';
            const style = TextStyle(fontWeight: FontWeight.w600);
            // Where the words would be cut, the button says enough.
            final said =
                box.maxWidth >=
                26 +
                    textWidth(context, words, style) +
                    16 +
                    finishWidth(context);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (said) ...[
                  Icon(
                    Icons.check_circle_outline,
                    size: 18,
                    color: colors.onSurface,
                  ),
                  const SizedBox(width: 8),
                  const Text(words, style: style),
                  const SizedBox(width: 16),
                ],
                Flexible(
                  child: FilledButton(
                    onPressed: onFinish,
                    child: const Text(
                      'Finish & export',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      case PairingOffer.sectionComplete:
        return Text(
          '${section!.name} has played all its rounds',
          key: const ValueKey('section-complete'),
          style: muted,
          overflow: TextOverflow.ellipsis,
          maxLines: 2,
          textAlign: TextAlign.right,
        );
      case PairingOffer.pairings:
        return LayoutBuilder(
          builder: (context, box) =>
              _pairings(context, state!, box.maxWidth, muted),
        );
    }
  }

  /// Below this much room, at the normal text size, a note beside the button
  /// is set small on up to three lines rather than cut.
  static const _tight = 640.0;

  /// How tall the control can get in [width]: a line of its own keeps as
  /// much, so nothing under it moves.
  static double heightIn(BuildContext context, double width) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return math.max(
      controlHeight,
      (width < _tight * scale ? 3 * 12 : 2 * 13) * _noteLeading * scale,
    );
  }

  static const _noteLeading = 1.25;

  /// The least a note is left beside a button that could use all the room.
  static const _noteRoom = 150.0;

  /// The room Finish & export takes by itself.
  static double finishWidth(BuildContext context) =>
      _buttonWidth(context, 'Finish & export');

  /// The room a plain button named [label] takes.
  static double _buttonWidth(BuildContext context, String label) =>
      textWidth(context, label, buttonTextOf(14)).ceil() + 26;

  /// Create pairings with what is to be said beside it, in [room]. The
  /// button is as wide as its words need, and a long section name in it gives
  /// way before the note does.
  Widget _pairings(
    BuildContext context,
    PostState state,
    double room,
    TextStyle muted,
  ) {
    final colors = Theme.of(context).colorScheme;
    final label = state.label;
    // The caution leads: it is the one to read before pressing.
    final caution = state.caution;
    final note = [?caution?.text, ?state.why].join(' ');
    // Waiting for results, the words lead to the boards without one.
    final leads =
        caution == null &&
        !state.setUp &&
        event.sections.any(
          (s) =>
              (section == null ? !s.sideGames : s.id == section!.id) &&
              s.rounds.any((r) => !r.complete),
        );
    // Combining is the usual answer to it, where there is another section.
    final combine =
        caution == null ||
            caution.sections.isEmpty ||
            event.sections.where((s) => !movedOut(s)).length < 2
        ? null
        : caution.sections.length == 1
        ? 'Combine ${caution.sections.single.name}…'
        : 'Combine sections…';
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final small = label != null && room < _tight * scale;
    final beside =
        (state.setUp ? _buttonWidth(context, 'Set up sections') + 8 : 0.0) +
        (note.isEmpty ? 0.0 : 12 + math.min(_noteRoom * scale, room / 3));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (note.isNotEmpty)
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(right: label == null ? 0 : 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (caution != null) ...[
                    Icon(
                      Icons.warning_amber_rounded,
                      key: const ValueKey('post-caution'),
                      size: 18,
                      color: attentionColor(colors),
                      semanticLabel: 'Caution',
                    ),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    // Its lines may not hold it all; hovering does.
                    child: Tooltip(
                      message: leads
                          ? 'Show the boards without a result'
                          : [?combine, note].join('\n'),
                      excludeFromSemantics: !leads,
                      child: _linked(
                        leads: leads,
                        combine: combine,
                        fontSize: small ? 12 : 13,
                        // Of three or more it is not known which belong
                        // together.
                        onPressed: () => onCombine([
                          if (caution!.sections.length <= 2)
                            for (final s in caution.sections) s.id,
                        ]),
                        Text(
                          note,
                          key: const ValueKey('post-blocked'),
                          style:
                              (leads
                                      ? TextStyle(color: colors.primary)
                                      : caution == null
                                      ? muted
                                      : TextStyle(color: colors.onSurface))
                                  .copyWith(
                                    fontSize: small ? 12 : 13,
                                    height: _noteLeading,
                                  ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: (small ? 3 : 2) - (combine == null ? 0 : 1),
                          // Beside its mark, the words start at it.
                          textAlign: caution == null
                              ? TextAlign.right
                              : TextAlign.left,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        // Setting the rounds is the next step while nothing can be paired
        // without it; beside Create pairings it is the quieter of the two.
        if (state.setUp)
          Padding(
            padding: EdgeInsets.only(
              left: note.isEmpty || label != null ? 0 : 12,
              right: label == null ? 0 : 8,
            ),
            child: label == null
                ? FilledButton(
                    key: const ValueKey('pair-set-up'),
                    onPressed: onSetUp,
                    child: const Text('Set up sections'),
                  )
                : OutlinedButton(
                    key: const ValueKey('pair-set-up'),
                    onPressed: onSetUp,
                    child: const Text('Set up sections'),
                  ),
          ),
        if (label != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: math.max(0, room - beside)),
            // While pairing, the label stays and an hourglass takes the
            // arrow's place: the button keeps its size, so nothing in the
            // row moves.
            child: FilledButton.icon(
              key: const ValueKey('pair-next-round'),
              onPressed: pairing ? null : onPair,
              icon: pairing
                  ? const Icon(
                      Icons.hourglass_top,
                      key: ValueKey('pairing-progress'),
                      size: 18,
                      semanticLabel: 'Creating pairings',
                    )
                  : const Icon(Icons.arrow_forward, size: 18),
              iconAlignment: IconAlignment.end,
              label: section == null
                  ? Text(label, overflow: TextOverflow.ellipsis)
                  : _sectionLabel(label, section!),
            ),
          ),
      ],
    );
  }

  /// The [note] under [combine], a link worded as what it does, with the
  /// two pressed as one. Only the note when there is nothing to combine.
  /// While results are missing ([leads]) the note itself is the link.
  Widget _linked(
    Text note, {
    required bool leads,
    required String? combine,
    required double fontSize,
    required VoidCallback onPressed,
  }) => combine == null
      ? InkWell(
          key: const ValueKey('show-missing'),
          canRequestFocus: leads,
          onTap: leads ? onShowMissing : null,
          child: note,
        )
      : TextButton(
          key: const ValueKey('post-combine'),
          onPressed: onPressed,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                combine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: fontSize, height: _noteLeading),
              ),
              note,
            ],
          ),
        );

  /// "Create pairings · Open · Round 2" with a long section name cut short
  /// in the middle of the label, so the round is always in view.
  Widget _sectionLabel(String label, Section section) => LayoutBuilder(
    builder: (context, box) {
      const start = 'Create pairings · ';
      final end = ' · Round ${section.rounds.length + 1}';

      // Too narrow even for the words around the name: one line, cut at
      // the end like any other label.
      if (box.maxWidth < textWidth(context, '$start…$end', const TextStyle())) {
        return Text(label, softWrap: false, overflow: TextOverflow.ellipsis);
      }
      return Semantics(
        label: label,
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(start, softWrap: false),
            Flexible(
              child: Text(
                section.name,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(end, softWrap: false),
          ],
        ),
      );
    },
  );
}

/// What Create pairings would do for [section] (null for every section):
/// its label, why it is held back, or that every round has been played.
PostState postState(Event e, Section? section) {
  final scope = section == null
      ? e.sections.where((s) => !s.sideGames).toList()
      : [section];
  if (scope.isEmpty) {
    return (
      label: null,
      why: 'Choose New section to put players in a section first.',
      complete: false,
      setUp: false,
      caution: null,
    );
  }
  final active = scope.where((s) => s.players.isNotEmpty).toList();
  if (active.isEmpty) {
    return (
      label: null,
      why: section == null
          ? 'Move players into a section first.'
          : movedOut(section)
          ? 'The players of ${section.name} are in another section now.'
          : 'Move players into ${section.name} first.',
      complete: false,
      setUp: false,
      caution: null,
    );
  }
  // A section a registration list named waits for its rounds to be set.
  final unset = active.where((s) => s.roundsUnset).toList();
  final setUp = unset.isNotEmpty;
  final unsetWhy = unset.isEmpty
      ? null
      : unset.length == 1
      ? '${unset.single.name} has no rounds set.'
      : '${unset.length} sections have no rounds set.';
  final open = active
      .where((s) => !s.roundsUnset && s.rounds.length < s.plannedRounds)
      .toList();
  if (open.isEmpty && setUp) {
    return (
      label: null,
      why: unsetWhy,
      complete: false,
      setUp: true,
      caution: null,
    );
  }
  int waiting(Section s) => [
    for (final r in s.rounds)
      for (final g in r.games)
        if (!g.outcome.resolved && !pairsWithoutResult(s, r.number, g)) g,
  ].length;
  if (open.isEmpty) {
    final missing = active
        .expand((s) => s.rounds)
        .expand((r) => r.games)
        .where((g) => !g.outcome.resolved)
        .length;
    if (missing == 0) {
      return (
        label: null,
        why: null,
        complete: true,
        setUp: false,
        caution: null,
      );
    }
    return (
      label: null,
      why:
          'Final pairings created · $missing ${missing == 1 ? 'result' : 'results'} still to enter.',
      complete: false,
      setUp: false,
      caution: null,
    );
  }
  final ready = open.where((s) => waiting(s) == 0).toList();
  final held = open.where((s) => waiting(s) > 0).toList();
  String results(int n) => '$n ${n == 1 ? 'result' : 'results'}';
  String? why;
  if (held.length == 1) {
    final s = held.single;
    why = section != null
        ? 'Round ${s.rounds.length + 1} can be paired after '
              '${waiting(s)} more ${waiting(s) == 1 ? 'result' : 'results'}.'
        : '${s.name} waits for ${results(waiting(s))}.';
  } else if (held.isNotEmpty) {
    final n = held.fold(0, (n, s) => n + waiting(s));
    why = '${held.length} sections wait for ${results(n)}.';
  }
  if (unsetWhy != null) why = [?why, unsetWhy].join(' ');
  if (ready.isEmpty) {
    return (
      label: null,
      why: why,
      complete: false,
      setUp: setUp,
      caution: null,
    );
  }
  // K03: flagged before round 1, never a reason to hold pairings back.
  final outside = ready
      .where((s) => s.rounds.isEmpty)
      .fold(0, (n, s) => n + sectionRangeProblems(e, s).length);
  if (outside > 0) {
    why = [
      ?why,
      '$outside ${outside == 1 ? 'player is' : 'players are'} rated '
          'outside what their section takes.',
    ].join(' ');
  }
  // Likewise said before round 1 and never a reason to hold back: a
  // section with too few players, which Combine or fewer rounds answers.
  final few = [
    for (final s in ready)
      if (s.rounds.isEmpty && tooFewPlayers(e, s) != null) s,
  ];
  // A note may ask for a bye in the round about to be paired.
  final notes = [
    for (final p in waitingNotes(e))
      if (ready.any((s) => s.players.contains(p.id))) p,
  ].length;
  final cautions = [
    if (notes > 0)
      '$notes registration ${notes == 1 ? 'note' : 'notes'} not reviewed.',
    if (few.length == 1)
      tooFewPlayers(e, few.single)!
    else if (few.length == 2)
      '${few.first.name} and ${few.last.name} have too few players.'
    // More names than that do not fit beside the button.
    else if (few.isNotEmpty)
      '${few.length} sections have too few players.',
  ];
  final caution = cautions.isEmpty
      ? null
      : (text: cautions.join(' '), sections: few);
  final numbers = ready.map((s) => s.rounds.length + 1).toSet();
  if (section != null) {
    return (
      label: 'Create pairings · ${section.name} · Round ${numbers.single}',
      why: why,
      complete: false,
      setUp: setUp,
      caution: caution,
    );
  }
  final round = numbers.length == 1
      ? 'Create pairings · Round ${numbers.single}'
      : 'Create pairings';
  final label = ready.length > 1 || e.sections.length > 1
      ? '$round · ${ready.length} ${ready.length == 1 ? 'section' : 'sections'}'
      : round;
  return (
    label: label,
    why: why,
    complete: false,
    setUp: setUp,
    caution: caution,
  );
}
