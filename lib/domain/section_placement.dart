import 'eligibility.dart';
import 'model.dart';
import 'pairing.dart' show unplayedRounds;

/// What stands between some players and the section they are to move to,
/// read by the move forms and by the move itself, so all say the same.
class MoveCheck {
  MoveCheck._(this.playing, this.unstarted, this.needsReason, this._uneven);

  /// [players] moving into [targetId]. Those in no section are entries, not
  /// moves, and nothing holds them back here.
  factory MoveCheck(Event event, Iterable<String> players, String targetId) {
    final moving = {
      for (final id in players)
        if (event.sectionOf(id) case final from? when from.id != targetId) id,
    };
    final affected = [
      if (moving.isNotEmpty)
        for (final s in event.sections)
          if (s.id == targetId || s.players.any(moving.contains)) s,
    ];
    bool open(Section s) => s.rounds.any((r) => !r.complete);
    final playing = [
      for (final s in affected)
        if (s.rounds
            .take(s.rounds.length - unplayedRounds(s))
            .any((r) => !r.complete))
          s,
    ];
    final unstarted = [
      for (final s in affected)
        if (open(s) && unplayedRounds(s) > 0) s,
    ];
    // As they stand once the pairings nobody has played are gone.
    int rounds(Section s) =>
        s.rounds.length - (unstarted.contains(s) ? unplayedRounds(s) : 0);
    return MoveCheck._(
      playing,
      unstarted,
      affected.any((s) => s.rounds.length > unplayedRounds(s)),
      // A round being played in one and paired in another levels out.
      affected.map(rounds).toSet().length < 2 ||
              playing.isNotEmpty &&
                  affected.map((s) => s.rounds.length).toSet().length < 2
          ? null
          : 'These sections have played different numbers of rounds '
                '(${[for (final s in affected) '${s.name} ${rounds(s)}'].join(', ')}), '
                'so players cannot move between them.',
    );
  }

  /// Sections with a round being played: its results come first.
  final List<Section> playing;

  /// Sections whose latest round is paired and not started. Its pairings
  /// must go before anyone moves, since they name the players as they are.
  final List<Section> unstarted;

  /// Whether rounds have been played, so the move goes on record with why.
  final bool needsReason;

  /// Why no results or unpairing would let these sections exchange players:
  /// they have played different numbers of rounds. Null when they have not.
  final String? _uneven;

  static String _round(Section s) => '${s.name} round ${s.rounds.length}';

  /// Why the move cannot be made yet whatever is unpaired, naming each
  /// section that holds it; null when nothing does.
  String? get problem {
    if (_uneven != null) return _uneven;
    if (playing.isEmpty) return null;
    final waits = [
      for (final s in playing)
        for (final r
            in s.rounds
                .take(s.rounds.length - unplayedRounds(s))
                .where((r) => !r.complete))
          '${s.name} round ${r.number} '
              '(${r.games.where((g) => !g.outcome.resolved).length} to come)',
    ];
    return 'Enter the results of the round being played before moving '
        'players between sections: ${nameList(waits)}.';
  }

  /// Why the move cannot be made while the pairings nobody has played stand,
  /// naming each section; null when there are none.
  String? get pairedProblem => unstarted.isEmpty
      ? null
      : '${nameList([for (final s in unstarted) _round(s)])} '
            '${unstarted.length == 1 ? 'is' : 'are'} paired and not started. '
            'Unpair ${unstarted.length == 1 ? 'it' : 'them'} before moving '
            'players between these sections.';

  /// What a move that unpairs those rounds will do, said before it does it.
  String? get unpairNotice => unstarted.isEmpty
      ? null
      : '${nameList([for (final s in unstarted) _round(s)])} '
            '${unstarted.length == 1 ? 'is' : 'are'} paired and not started. '
            'Moving also unpairs ${unstarted.length == 1 ? 'it' : 'them'}, so '
            'create pairings again afterwards. One Undo takes back both.';
}

/// A section everyone has moved out of since it played, as when it was
/// combined into another: only its games are left.
bool movedOut(Section s) => s.players.isEmpty && s.rounds.isNotEmpty;

/// Players still playing who are in no section, so no round pairs them.
List<Player> unplacedPlayers(Event event) {
  final placed = event.sections.expand((s) => s.players).toSet();
  return [
    for (final p in event.players)
      if (!p.withdrawn && !p.house && !placed.contains(p.id)) p,
  ];
}

/// "3 players are in no section: Lee, Ann; Diaz, Bo."
String unplacedNote(List<Player> loose) =>
    '${loose.length} ${loose.length == 1 ? 'player is' : 'players are'} in no '
    'section: ${loose.take(8).map((p) => p.name).join('; ')}'
    '${loose.length > 8 ? '; and ${loose.length - 8} more' : ''}.';

/// Registration lists name each entry's section in words ("Under 1000",
/// "U1000", "championship"). Two labels name the same section when they
/// agree ignoring case, spacing, punctuation and "Under" written as "U".
String sectionKey(String label) => label
    .toLowerCase()
    .replaceAll(RegExp(r'\bunder\s*(?=\d)'), 'u')
    .replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Where the section labels of a registration list put its entries: into
/// an existing section that has not been paired, into a new Swiss section
/// named by the label, or nowhere, with the reason. Players already in a
/// section stay where they are.
class SectionPlan {
  SectionPlan._(this.joins, this.creates, this.skipped);

  /// Player ID → the existing section they join.
  final Map<String, String> joins;

  /// A new section's name, as the list first writes it → its players.
  final Map<String, List<String>> creates;

  /// Player ID → why they stay out of every section.
  final Map<String, String> skipped;

  bool get isEmpty => joins.isEmpty && creates.isEmpty;

  /// The new section [playerId] would start, or null.
  String? createdFor(String playerId) =>
      creates.entries.where((c) => c.value.contains(playerId)).firstOrNull?.key;
}

/// Plans where [labels] (player ID → section label) put each player of
/// [event], or each new player about to be added to it.
SectionPlan planSections(Event event, Map<String, String> labels) {
  final joins = <String, String>{}, skipped = <String, String>{};
  final creates = <String, List<String>>{};
  final names = <String, String>{};
  for (final MapEntry(key: id, value: label) in labels.entries) {
    final key = sectionKey(label);
    if (key.isEmpty) continue;
    if (event.players.any((p) => p.id == id) && event.sectionOf(id) != null) {
      continue;
    }
    final matches = [
      for (final s in event.sections)
        if (sectionKey(s.name) == key) s,
    ];
    if (matches.length > 1) {
      skipped[id] =
          '${matches.length} sections match "${label.trim()}". Choose one on the Players page.';
    } else if (matches.singleOrNull case final s?) {
      if (s.rounds.isNotEmpty) {
        skipped[id] =
            '${s.name} is already paired. Add late entries from the player card.';
      } else {
        joins[id] = s.id;
      }
    } else {
      final name = names.putIfAbsent(key, () => label.trim());
      (creates[name] ??= []).add(id);
    }
  }
  return SectionPlan._(joins, creates, skipped);
}

/// [event] with [plan] carried out. Every planned player must already be in
/// the event. New sections are Swiss, on the next free boards, with the
/// rating cap their name announces ("U1800"). They take [rounds] planned
/// rounds; without [rounds] the number is left for the director to set
/// ([Section.roundsUnset]) and the section is not paired until then. A
/// section that grows keeps its boards unless it now runs into another's.
Event applySectionPlan(
  Event event,
  SectionPlan plan, {
  int? rounds,
  required String Function() newId,
}) {
  if (plan.isEmpty) return event;
  if (plan.creates.isNotEmpty &&
      rounds != null &&
      (rounds < 1 || rounds > 32)) {
    throw const TournamentException('A section has from 1 to 32 rounds.');
  }
  final joining = <String, List<String>>{};
  for (final MapEntry(key: player, value: section) in plan.joins.entries) {
    (joining[section] ??= []).add(player);
  }
  // Players join in the order the event lists them, as an import adds them.
  final order = {for (final (i, p) in event.players.indexed) p.id: i};
  int byOrder(String a, String b) => order[a]!.compareTo(order[b]!);
  final grown = [
    for (final s in event.sections)
      if (joining[s.id] case final ids?)
        s.copy(
          players: [
            ...s.players,
            ...[...ids]..sort(byOrder),
          ],
          // A manual quad schedule names roster slots, which shift.
          quadPairings: const [],
        )
      else
        s,
  ];
  final sections = keepBoardRanges(
    event.sections,
    grown,
    joining.keys.toSet(),
    out: event.withdrawnIds,
  );
  for (final MapEntry(key: name, value: ids) in plan.creates.entries) {
    sections.add(
      Section(
        id: newId(),
        name: name,
        players: [...ids]..sort(byOrder),
        plannedRounds: rounds ?? 3,
        roundsUnset: rounds == null,
        ratingCeiling: ratingCapInName(name),
        boardStart: nextBoard(sections),
      ),
    );
  }
  return event.copy(sections: sections);
}
