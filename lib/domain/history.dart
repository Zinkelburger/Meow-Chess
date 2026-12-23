import 'dart:convert';

import 'knockout.dart';
import 'ladder.dart';
import 'fide.dart';
import 'fixed_schedule.dart' show crenshawTable;
import 'model.dart';
import 'pairing.dart' show hasFixedQuadSchedule;
import 'section_placement.dart' show movedOut;
import 'team_standings.dart' show TeamScoring;
import 'tiebreaks.dart';

/// One saved state of the event. Every command creates a node whose parent is
/// the node the event was at, so going back and changing something starts a
/// branch instead of discarding the later states.
class HistoryNode {
  const HistoryNode({
    required this.id,
    required this.parent,
    required this.action,
    required this.timestamp,
    required this.lastVisit,
  });
  final int id;
  final int? parent;
  final String action, timestamp;

  /// Audit id of the last time the event was at this node; forward follows
  /// the most recently visited child, like a chess GUI returning to the line
  /// it came from.
  final int lastVisit;
}

/// Where one history row sits in the drawn graph. Lanes are columns; [top]
/// and [bottom] hold, per lane, the child whose line enters from above or
/// continues below (null when the lane is empty there).
class GraphRow {
  const GraphRow(this.node, this.lane, this.top, this.bottom, this.merges);
  final HistoryNode node;
  final int lane;
  final List<int?> top, bottom;

  /// Lanes whose branch forks from this node.
  final List<int> merges;
}

enum NodeStyle { past, future, branch }

class HistoryGraph {
  HistoryGraph(Iterable<HistoryNode> nodes, this.head)
    : nodes = {for (final n in nodes) n.id: n} {
    for (final n in this.nodes.values) {
      if (n.parent != null) (children[n.parent!] ??= []).add(n.id);
    }
    for (int? id = head; id != null; id = this.nodes[id]?.parent) {
      past.add(id);
    }
    for (var id = forwardOf(head); id != null; id = forwardOf(id)) {
      future.add(id);
    }
  }
  final Map<int, HistoryNode> nodes;
  final int? head;
  final Map<int, List<int>> children = {};

  /// The current node and everything before it.
  final Set<int> past = {};

  /// The line Forward walks, from the current node to its tip.
  final List<int> future = [];

  int? get back => nodes[head]?.parent;
  int? get forward => future.firstOrNull;

  int? forwardOf(int? id) {
    final next = children[id];
    if (next == null || next.isEmpty) return null;
    // The most recently visited child; between equal visits the older
    // node, so the result never depends on the order the nodes came in.
    return next.reduce((a, b) {
      final va = nodes[a]!.lastVisit, vb = nodes[b]!.lastVisit;
      if (va != vb) return va > vb ? a : b;
      return a < b ? a : b;
    });
  }

  NodeStyle style(int id) => past.contains(id)
      ? NodeStyle.past
      : future.contains(id)
      ? NodeStyle.future
      : NodeStyle.branch;

  /// Each saved side branch stays addressable by its first operation, including
  /// any further forks below it. Collapsing only changes the presentation.
  late final Map<int, List<int>> branches = () {
    final result = <int, List<int>>{};
    final roots = <int, int>{};
    final ids = nodes.keys.toList()..sort();
    for (final id in ids) {
      if (style(id) != NodeStyle.branch) continue;
      final root = roots[nodes[id]!.parent] ?? id;
      roots[id] = root;
      (result[root] ??= []).add(id);
    }
    return result;
  }();

  HistoryGraph folded(Set<int> expanded) {
    final hidden = <int>{
      for (final entry in branches.entries)
        if (!expanded.contains(entry.key)) ...entry.value.skip(1),
    };
    return HistoryGraph(
      nodes.values.where((n) => !hidden.contains(n.id)),
      head,
    );
  }

  /// Operations to undo (newest first) and apply (oldest first), through the
  /// common ancestor. This also describes restores across saved branches.
  ({List<int> undo, List<int> apply}) pathTo(int target) {
    if (!nodes.containsKey(target)) throw ArgumentError.value(target);
    final apply = <int>[];
    int? common = target;
    while (common != null && !past.contains(common)) {
      apply.add(common);
      common = nodes[common]!.parent;
    }
    final undo = <int>[];
    for (var id = head; id != common && id != null; id = nodes[id]!.parent) {
      undo.add(id);
    }
    return (undo: undo, apply: apply.reversed.toList());
  }

  /// Rows newest first. The current line (past and future) always keeps lane
  /// 0 so side branches hang off a straight spine.
  late final List<GraphRow> rows = () {
    final rows = <GraphRow>[];
    // Each lane waits for the parent of the child drawn last in it; lane 0
    // starts reserved for the tip of the current line, with no line above it.
    final waiting = <int?>[future.lastOrNull ?? head];
    final from = <int?>[null];
    final ids = nodes.keys.toList()..sort((a, b) => b - a);
    for (final id in ids) {
      final node = nodes[id]!;
      final top = [...from];
      final joining = [
        for (var i = 0; i < waiting.length; i++)
          if (waiting[i] == id) i,
      ];
      int lane;
      if (joining.isEmpty) {
        lane = waiting.indexOf(null, 1);
        if (lane < 0) {
          lane = waiting.length;
          waiting.add(null);
          from.add(null);
          top.add(null);
        }
      } else {
        lane = joining.first;
      }
      for (final m in joining.skip(1)) {
        waiting[m] = null;
        from[m] = null;
      }
      waiting[lane] = node.parent;
      from[lane] = node.parent == null ? null : id;
      while (waiting.length > 1 && waiting.last == null) {
        waiting.removeLast();
        from.removeLast();
      }
      rows.add(GraphRow(node, lane, top, [...from], joining.skip(1).toList()));
    }
    return rows;
  }();
}

String _name(Event before, Event after, String id) =>
    (after.players.where((p) => p.id == id).firstOrNull ??
            before.players.where((p) => p.id == id).firstOrNull)
        ?.name ??
    'Unknown player';

String _list(Iterable<String> names) {
  final all = names.toList();
  return all.length <= 4
      ? all.join('; ')
      : '${all.take(3).join('; ')}; and ${all.length - 3} more';
}

String _format(Format f) => f.label;

/// A section in a sentence: "the Open", but "U2000".
String _placeName(Section s) =>
    s.name.toLowerCase() == 'open' ? 'the ${s.name}' : s.name;

/// Knockout bracket changes: the seeding set, and the director's decisions
/// on drawn matches ("X advances over Y: reason").
List<String> _bracketChanges(
  Event after,
  Section o,
  Section s,
  String Function(String) name,
) {
  // These compare what is stored: setting a value to its default is a
  // change too.
  final was = o.bracket.toJson(), now = s.bracket.toJson();
  if (jsonEncode(was) == jsonEncode(now)) return const [];
  final out = <String>[];
  if (jsonEncode(was['seeds']) != jsonEncode(now['seeds'])) {
    out.add('seeding set');
  }
  if (was['gamesPerMatch'] != now['gamesPerMatch']) {
    out.add('${s.bracket.gamesPerMatch}-game matches');
  }
  if (was['tiebreak'] != now['tiebreak']) {
    out.add('ties: ${s.bracket.tiebreak.label.toLowerCase()}');
  }
  String key(BracketDecision d) => '${d.board}/${d.advanced}/${d.reason}';
  Set<String> decisions(Section x) => {
    for (final r in x.bracket.rounds)
      for (final d in r.decisions) key(d),
  };
  final before = decisions(o);
  final matches = s.format == Format.knockout && s.players.length >= 2
      ? knockoutBracket(after, s).stages.expand((st) => st.matches).toList()
      : const <KnockoutMatch>[];
  for (final r in s.bracket.rounds) {
    for (final d in r.decisions) {
      if (before.contains(key(d))) continue;
      final who = '${d.advanced}';
      final match = matches
          .where((m) => m.board == d.board && m.advanced == who)
          .firstOrNull;
      final over = match?.eliminated;
      out.add(
        '${name(who)} advances${over == null ? '' : ' over ${name(over)}'}: ${d.reason}',
      );
    }
  }
  return out;
}

String _short(String text) {
  final line = text.replaceAll('\n', ' ').trim();
  if (line.isEmpty) return '(empty)';
  // Count code points, so an emoji is never cut in half.
  final runes = line.runes;
  return runes.length > 40
      ? '“${String.fromCharCodes(runes.take(39))}…”'
      : '“$line”';
}

/// Whether a record differs in a stored value nobody describes: every key of
/// [before] and [after] but the [told] ones. A field added to the file later
/// is then noticed in each record that has it, even beside changes that do
/// have a description.
bool _otherwiseChanged(Json before, Json after, Set<String> told) =>
    {...before.keys, ...after.keys}
        .difference(told)
        .any((key) => jsonEncode(before[key]) != jsonEncode(after[key]));

/// Stored event values [describeChanges] has words for, and those that only
/// record the file's own state.
const _toldEvent = {
  'id',
  'revision',
  'backupFolder',
  'lastBackupRevision',
  'name',
  'date',
  'endDate',
  'city',
  'state',
  'zip',
  'level',
  'timeControl',
  'venue',
  'tdId',
  'assistantTdId',
  'otherTdIds',
  'affiliateId',
  'notes',
  'submission',
  'policy',
  'practice',
  'useTiebreaks',
  'tiebreaks',
  'fideTiebreaks',
  'fide',
  'rosterSource',
  'playUpLimit',
  'online',
  'rulings',
  'colorToss',
  'players',
  'sections',
  'transitions',
};
const _toldPlayer = {
  'id',
  'personId',
  'name',
  'memberId',
  'rating',
  'checkedIn',
  'withdrawn',
  'club',
  'team',
  'avoid',
  'notes',
  'registrationNote',
  'noteHandled',
  'source',
  'house',
  'byes',
  'state',
  'reportName',
  'ratingEvidence',
  'membershipEvidence',
  'pairingRating',
  'prizeRating',
  'ratingNote',
  'foreignRating',
  'foreignFederation',
  'fixedBoard',
  'reentryOf',
  'irrevocableByes',
  'computer',
  'fideId',
  'fideStandard',
  'fideRapid',
  'fideBlitz',
  'title',
  'federation',
  'birthDate',
  'sex',
  'fideEvidence',
};
const _toldSection = {
  'id',
  'name',
  'players',
  'format',
  'plannedRounds',
  'boardStart',
  'doubleGames',
  'rounds',
  'ratingCeiling',
  'ratingFloor',
  'rangeExceptions',
  'timeControl',
  'startDate',
  'endDate',
  'sideGames',
  'quadPairings',
  'accelerated',
  'avoidTeammates',
  'variations',
  'byeRules',
  'prizes',
  'rrTable',
  'doubleCycle',
  'homeTeam',
  'holland',
  'bracket',
  'partners',
  'unrated',
  'fideRated',
  'fideRanking',
  'pabPoints',
  'roundsUnset',
  // Fixed by posting round 1, and freed by taking it back.
  'fideOrder',
  'bakuLast',
};
const _toldRound = {
  'number',
  'games',
  'byes',
  'postedAt',
  'startedAt',
  'policy',
  'note',
  // These follow the pairings, whose own changes are listed.
  'revision',
  'explanations',
};
const _toldGame = {
  'id',
  'white',
  'black',
  'board',
  'leg',
  'outcome',
  'note',
  'pairingAssumption',
  'pairingReason',
  'adjudicated',
  'prizeOutcome',
  'whitePartner',
  'blackPartner',
  'shortGame',
};

/// Whether round [r] of [after] was, in [before], only on the section's
/// fixed quad schedule. Its boards were on screen all along; entering its
/// first result is what saved it.
bool _onlyScheduled(Section before, Section after, Round r) =>
    hasFixedQuadSchedule(before) &&
    hasFixedQuadSchedule(after) &&
    !before.rounds.any((x) => x.number == r.number);

/// Round [r] of [after] as it stood in [before], or null when it was not
/// there. A quad round first saved by its result stood on the schedule
/// without one.
Round? _roundBefore(Section before, Section after, Round r) =>
    before.rounds.where((x) => x.number == r.number).firstOrNull ??
    (_entered(r) && _onlyScheduled(before, after, r)
        ? r.copy(
            games: [
              for (final g in r.games)
                g.copy(
                  outcome: Outcome.unreported,
                  note: '',
                  pairingAssumption: null,
                  pairingReason: '',
                ),
            ],
          )
        : null);

/// Whether anything was entered at a board of [r].
bool _entered(Round r) =>
    r.hasPlay || r.games.any((g) => g.pairingAssumption != null);

/// Plain-language list of what differs from [before] to [after], for
/// reviewing a history step or what a restore would change. Notes are cut
/// to a line unless [wholeNotes]: a correction's note is why it was made.
List<String> describeChanges(
  Event before,
  Event after, {
  bool includePrevious = true,
  bool wholeNotes = false,
}) {
  final out = <String>[];
  String quoted(String note) =>
      wholeNotes && note.trim().isNotEmpty ? '“${note.trim()}”' : _short(note);
  String value(Object before, Object after) =>
      includePrevious ? '$before → $after' : '$after';
  String name(String id) => _name(before, after, id);
  final a = before.toJson(), b = after.toJson();
  for (final (key, label) in [
    ('name', 'Event name'),
    ('date', 'Date'),
    ('endDate', 'End date'),
    ('city', 'City'),
    ('state', 'State'),
    ('zip', 'ZIP code'),
    ('level', 'Rating report section type'),
    ('timeControl', 'Time control'),
    ('venue', 'Venue'),
    ('tdId', 'TD ID'),
    ('assistantTdId', 'Assistant chief TD ID'),
    ('otherTdIds', 'Other TD IDs'),
    ('affiliateId', 'Affiliate ID'),
    ('notes', 'Event notes'),
    ('submission', 'Submission notes'),
    ('policy', 'Event policy'),
  ]) {
    if (a[key] != b[key]) {
      out.add('$label: ${value(_short('${a[key]}'), _short('${b[key]}'))}');
    }
  }
  if (before.practice != after.practice) {
    out.add(
      after.practice ? 'Marked as a practice copy' : 'Practice mark removed',
    );
  }

  if (before.useTiebreaks != after.useTiebreaks) {
    out.add(
      after.useTiebreaks
          ? 'Tie-break rankings enabled'
          : 'Tie-break rankings disabled',
    );
  }
  if (before.tiebreaks.join('|') != after.tiebreaks.join('|')) {
    out.add(
      after.tiebreaks.isEmpty
          ? 'Tie-break order: US Chess default'
          : 'Tie-break order: ${after.tiebreaks.map(tiebreakLabel).join(', ')}',
    );
  }
  if (before.fideTiebreaks.join('|') != after.fideTiebreaks.join('|')) {
    out.add(
      after.fideTiebreaks.isEmpty
          ? 'FIDE tie-break order: C.07 default'
          : 'FIDE tie-break order: ${after.fideTiebreaks.join(', ')}',
    );
  }
  if (jsonEncode(before.fide.toJson()) != jsonEncode(after.fide.toJson())) {
    out.add('FIDE officials and federation changed');
  }
  if (jsonEncode(before.rosterSource) != jsonEncode(after.rosterSource)) {
    out.add('Roster source changed');
  }
  if (before.playUpLimit != after.playUpLimit) {
    out.add(
      after.playUpLimit == 0
          ? 'Play-up limit removed'
          : 'Play-up limit ${value(before.playUpLimit, after.playUpLimit)} points',
    );
  }
  if (before.online != after.online) {
    out.add(after.online ? 'Marked as an online event' : 'Online mark removed');
  }
  if (before.rulings.length != after.rulings.length) {
    final added = after.rulings.length - before.rulings.length;
    out.add(
      added > 0
          ? 'Logged ${added == 1 ? 'a' : '$added'} ${after.rulings.last['kind'] ?? 'ruling'}${added == 1 ? '' : 's'}: ${quoted('${after.rulings.last['text'] ?? ''}')}'
          : 'Removed ${-added == 1 ? 'a log entry' : '${-added} log entries'}',
    );
  } else if (jsonEncode(before.rulings) != jsonEncode(after.rulings)) {
    out.add('Rulings log edited');
  }
  // Pairing round 1 records the toss it used; that is part of the pairing.
  final firstPaired = after.sections.any(
    (s) =>
        s.rounds.isNotEmpty &&
        before.sections.any((o) => o.id == s.id && o.rounds.isEmpty),
  );
  if (before.colorToss != after.colorToss && !firstPaired) {
    out.add(switch (after.colorToss) {
      ColorToss.none => 'Coin toss cleared',
      ColorToss.higherWhite =>
        'Coin toss: the higher-rated player on board 1 has White',
      ColorToss.higherBlack =>
        'Coin toss: the higher-rated player on board 1 has Black',
    });
  }
  if (_otherwiseChanged(a, b, _toldEvent)) {
    out.add('Other event details changed');
  }

  final oldPlayers = {for (final p in before.players) p.id: p};
  final newPlayers = {for (final p in after.players) p.id: p};
  final added = after.players.where((p) => !oldPlayers.containsKey(p.id));
  final removed = before.players.where((p) => !newPlayers.containsKey(p.id));
  // One new entry put straight into a section is one thing done.
  final entrant = added.length == 1 ? added.single : null;
  final enteredIn = entrant == null
      ? null
      : after.sections
            .where(
              (s) =>
                  s.players.contains(entrant.id) &&
                  before.sections.any((o) => o.id == s.id),
            )
            .firstOrNull;
  if (enteredIn != null) {
    out.add('Added ${entrant!.name} to ${enteredIn.name}');
  } else if (added.isNotEmpty) {
    out.add(
      'Added ${added.length == 1 ? '' : '${added.length} players: '}${_list(added.map((p) => p.name))}',
    );
  }
  if (removed.isNotEmpty) {
    out.add(
      'Removed ${removed.length == 1 ? '' : '${removed.length} players: '}${_list(removed.map((p) => p.name))}',
    );
  }
  // What the director did to the sections is said here, before what followed
  // from it: byes and pairings that went, and boards that shifted.
  final lead = out.length, done = <String>[], boards = <String>[];
  for (final p in after.players) {
    final o = oldPlayers[p.id];
    if (o == null) continue;
    final edits = [
      if (o.name != p.name) 'renamed from ${o.name}',
      if (o.rating != p.rating) 'rating ${value(o.rating, p.rating)}',
      if (o.pairingRating != p.pairingRating)
        'pairing rating ${value(o.pairingRating == 0 ? 'published' : o.pairingRating, p.pairingRating == 0 ? 'published' : p.pairingRating)}',
      if (o.prizeRating != p.prizeRating)
        'prize rating ${value(o.prizeRating == 0 ? 'published' : o.prizeRating, p.prizeRating == 0 ? 'published' : p.prizeRating)}',
      if (o.ratingNote != p.ratingNote)
        'rating cause ${_short(p.ratingNote.isEmpty ? '(none)' : p.ratingNote)}',
      if (o.foreignRating != p.foreignRating ||
          o.foreignFederation != p.foreignFederation)
        'foreign rating ${p.foreignRating == 0 ? '(none)' : '${p.foreignFederation} ${p.foreignRating}'}',
      if (o.computer != p.computer)
        p.computer ? 'marked computer entrant' : 'no longer a computer entrant',
      for (final r in p.irrevocableByes.difference(o.irrevocableByes))
        'round $r bye declared irrevocable',
      for (final r in o.irrevocableByes.difference(p.irrevocableByes))
        'round $r irrevocable declaration withdrawn',
      if (o.state != p.state)
        'state ${value(_short(o.state), _short(p.state))}',
      if (o.reportName != p.reportName)
        'rating report name ${value(_short(o.reportName), _short(p.reportName))}',
      if (o.personId != p.personId) 'linked person identity changed',
      if (o.source != p.source) 'registration source changed',
      if (jsonEncode(o.ratingEvidence) != jsonEncode(p.ratingEvidence))
        'rating evidence changed',
      if (o.membershipEvidence.toString() != p.membershipEvidence.toString())
        'US Chess membership: ${p.membershipEvidence['expiration'] ?? 'date unavailable'} (${p.membershipEvidence['status'] ?? p.membershipEvidence['provider'] ?? 'unknown'})',
      if (o.fideId != p.fideId)
        'FIDE ID ${value(o.fideId.isEmpty ? '(none)' : o.fideId, p.fideId.isEmpty ? '(none)' : p.fideId)}',
      for (final (label, a, b) in [
        ('FIDE standard', o.fideStandard, p.fideStandard),
        ('FIDE rapid', o.fideRapid, p.fideRapid),
        ('FIDE blitz', o.fideBlitz, p.fideBlitz),
      ])
        if (a != b)
          '$label ${value(a == 0 ? 'unrated' : a, b == 0 ? 'unrated' : b)}',
      if (o.title != p.title)
        'title ${value(o.title.isEmpty ? '(none)' : o.title, p.title.isEmpty ? '(none)' : p.title)}',
      if (o.federation != p.federation)
        'federation ${value(_short(o.federation), _short(p.federation))}',
      if (o.birthDate != p.birthDate)
        'birth date ${value(_short(o.birthDate), _short(p.birthDate))}',
      if (o.sex != p.sex) 'sex ${value(_short(o.sex), _short(p.sex))}',
      if (o.memberId != p.memberId)
        'US Chess ID ${value(o.memberId.isEmpty ? '(none)' : o.memberId, p.memberId.isEmpty ? '(none)' : p.memberId)}',
      if (o.checkedIn != p.checkedIn)
        p.checkedIn ? 'checked in' : 'check-in cleared',
      if (o.withdrawn != p.withdrawn) p.withdrawn ? 'withdrawn' : 'reinstated',
      if (o.club != p.club) 'club ${value(_short(o.club), _short(p.club))}',
      if (o.team != p.team) 'team ${value(_short(o.team), _short(p.team))}',
      for (final id in p.avoid.difference(o.avoid))
        'do not pair with ${_name(before, after, id)}',
      for (final id in o.avoid.difference(p.avoid))
        'may pair with ${_name(before, after, id)} again',
      if (o.notes != p.notes) 'notes ${quoted(p.notes)}',
      if (o.registrationNote != p.registrationNote)
        'registration note ${quoted(p.registrationNote)}',
      if (o.noteWaiting != p.noteWaiting &&
          o.registrationNote == p.registrationNote)
        p.noteWaiting
            ? 'registration note reopened'
            : 'registration note dealt with',
      if (o.house != p.house)
        p.house ? 'marked house player' : 'no longer house player',
      for (final r in {...o.byes.keys, ...p.byes.keys}.toList()..sort())
        if (o.byes[r] != p.byes[r])
          p.byes[r] == null
              ? 'round $r bye cancelled'
              : 'round $r bye (${scoreText(p.byes[r]!)} pt)',
      if (o.fixedBoard != p.fixedBoard)
        p.fixedBoard == 0
            ? 'fixed board removed'
            : 'fixed at board ${p.fixedBoard}',
      if (o.reentryOf != p.reentryOf)
        p.reentryOf.isEmpty
            ? 'no longer a re-entry'
            : 're-entry of ${name(p.reentryOf)}',
      if (jsonEncode(o.fideEvidence) != jsonEncode(p.fideEvidence))
        'FIDE rating evidence changed',
      if (_otherwiseChanged(o.toJson(), p.toJson(), _toldPlayer))
        'other details changed',
    ];
    if (edits.isNotEmpty) out.add('${p.name}: ${edits.join(', ')}');
  }

  final oldSections = {for (final s in before.sections) s.id: s};
  final newIds = after.sections.map((s) => s.id).toSet();
  final combined = <(String, String)>{};
  // A section that is gone, or left with only its games.
  for (final s in before.sections.where(
    (s) =>
        !newIds.contains(s.id) ||
        s.players.isNotEmpty &&
            after.sections.any((x) => x.id == s.id && movedOut(x)),
  )) {
    // All its players went to one other section: the two were combined.
    final into = s.players.isEmpty
        ? null
        : after.sections
              .where(
                (x) =>
                    x.id != s.id &&
                    oldSections.containsKey(x.id) &&
                    s.players.every(x.players.contains),
              )
              .firstOrNull;
    if (into != null) {
      done.add('Combined ${s.name} into ${into.name}');
      combined.add((s.id, into.id));
    } else if (!newIds.contains(s.id)) {
      out.add('Removed section ${s.name}');
    }
  }
  for (final s in after.sections) {
    if (oldSections.containsKey(s.id)) continue;
    done.add(
      'Created section ${s.name}'
      '${s.players.isEmpty ? '' : ' with ${counted(s.players.length, 'player')}'}',
    );
  }
  // Who changed section, said once as a move and not as players lost here
  // and found there.
  final wasIn = {
    for (final s in before.sections)
      for (final id in s.players) id: s,
  };
  final nowIn = {for (final s in after.sections) ...s.players};
  final moved = <String>{};
  for (final s in after.sections) {
    final from = <String, List<String>>{};
    for (final id in s.players) {
      final o = wasIn[id];
      if (o == null || o.id == s.id || combined.contains((o.id, s.id))) {
        continue;
      }
      (from[_placeName(o)] ??= []).add(name(id));
      moved.add(id);
    }
    for (final MapEntry(key: old, value: names) in from.entries) {
      done.add(
        names.length == 1
            ? 'Moved ${names.single} from $old to ${_placeName(s)}'
            : 'Moved ${names.length} players from $old to ${_placeName(s)}: '
                  '${_list(names)}',
      );
    }
  }
  out.insertAll(lead, done);
  for (final s in after.sections) {
    final o = oldSections[s.id];
    if (o == null) continue;
    final label = s.name;
    final settings = [
      if (o.name != s.name) 'renamed from ${o.name}',
      if (o.format != s.format)
        'format ${value(_format(o.format), _format(s.format))}',
      if (o.roundsUnset && !s.roundsUnset)
        'rounds set to ${s.plannedRounds}'
      else if (!o.roundsUnset && s.roundsUnset)
        'number of rounds not set'
      else if (o.plannedRounds != s.plannedRounds && s.format != Format.ladder)
        'rounds ${value(o.plannedRounds, s.plannedRounds)}',
      if (o.ratingCeiling != s.ratingCeiling)
        'rating ceiling ${value(o.ratingCeiling, s.ratingCeiling)}',
      if (o.ratingFloor != s.ratingFloor)
        'lowest rating ${value(o.ratingFloor, s.ratingFloor)}',
      for (final id in s.rangeExceptions.keys)
        if (!o.rangeExceptions.containsKey(id))
          'allowed ${_name(before, after, id)} outside the rating range: ${s.rangeExceptions[id]}',
      for (final id in o.rangeExceptions.keys)
        if (!s.rangeExceptions.containsKey(id))
          'rating-range exception for ${_name(before, after, id)} cleared',
      if (o.timeControl != s.timeControl)
        'time control ${value(_short(o.timeControl), _short(s.timeControl))}',
      if (o.startDate != s.startDate)
        'first day ${value(_short(o.startDate), _short(s.startDate))}',
      if (o.endDate != s.endDate)
        'last day ${value(_short(o.endDate), _short(s.endDate))}',
      if (o.sideGames != s.sideGames)
        s.sideGames ? 'side games enabled' : 'side games disabled',
      if (jsonEncode(o.quadPairings) != jsonEncode(s.quadPairings))
        'quad pairing schedule changed',
      if (o.doubleGames != s.doubleGames)
        s.doubleGames ? 'double games' : 'single games',
      if (jsonEncode(o.byeRules.toJson()) != jsonEncode(s.byeRules.toJson()))
        'bye policy: ${s.byeRules.describe()}',
      if (jsonEncode({...o.prizes.toJson()}..remove('teams')) !=
          jsonEncode({...s.prizes.toJson()}..remove('teams')))
        'prize table changed',
      if (jsonEncode(o.prizes.toJson()['teams']) !=
          jsonEncode(s.prizes.toJson()['teams']))
        switch (s.prizes.teamAwardsOrNull) {
          null => 'team awards off',
          final awards =>
            'team awards: ${awards.method == TeamScoring.rollins ? 'Rollins' : 'top'} ${awards.counting} count',
        },
      ..._bracketChanges(after, o, s, name),
      if (o.unrated != s.unrated || o.fideRated != s.fideRated)
        'rated by ${RatedBy.of(s).label}',
      if (o.fideRanking != s.fideRanking)
        'FIDE ranking ${s.fideRanking.isEmpty ? 'default' : s.fideRanking}',
      if (o.pabPoints != s.pabPoints)
        'pairing-allocated bye scores ${const ['nothing', 'a draw', 'a win'][s.pabPoints]}',
      if (jsonEncode(o.partners) != jsonEncode(s.partners))
        s.partners.isEmpty
            ? 'partnerships cleared'
            : 'partnerships ${_list(s.partners.map((p) => p.map(name).join(' / ')))}',
      if (o.accelerated != s.accelerated)
        switch (s.accelerated) {
          Acceleration.none => 'accelerated pairings off',
          Acceleration.addedScore => 'accelerated pairings: added score',
          Acceleration.adjustedRating =>
            'accelerated pairings: adjusted rating',
          Acceleration.sixths => 'accelerated pairings: sixths',
          Acceleration.baku => 'accelerated pairings: Baku',
        },
      if (o.avoidTeammates != s.avoidTeammates)
        s.avoidTeammates ? 'team-mates kept apart' : 'team-mates may be paired',
      for (final v in s.variations.difference(o.variations))
        'pairing variation on: ${v.label}',
      for (final v in o.variations.difference(s.variations))
        'pairing variation off: ${v.label}',
      if (o.rrTable != s.rrTable)
        'round-robin table: ${s.rrTable == crenshawTable ? 'Crenshaw-Berger' : 'circle method'}',
      if (o.doubleCycle != s.doubleCycle)
        s.doubleCycle
            ? 'double round robin in two cycles'
            : 'second cycle removed',
      if (o.homeTeam != s.homeTeam)
        'home team ${value(_short(o.homeTeam), _short(s.homeTeam))}',
      if (jsonEncode(o.holland.toJson()) != jsonEncode(s.holland.toJson()))
        'Holland stage changed',
      if (_otherwiseChanged(o.toJson(), s.toJson(), _toldSection))
        'other settings changed',
    ];
    if (settings.isNotEmpty) out.add('$label: ${settings.join(', ')}');
    if (o.boardStart != s.boardStart) {
      boards.add('$label: first board ${value(o.boardStart, s.boardStart)}');
    }
    final joined = s.players.where((id) => !o.players.contains(id));
    final left = o.players.where((id) => !s.players.contains(id));
    final told = s.id == enteredIn?.id ? entrant!.id : null;
    final entered = joined.where((id) => id != told && !moved.contains(id));
    final gone = left.where((id) => !nowIn.contains(id));
    if (entered.isNotEmpty) {
      out.add('$label: added ${_list(entered.map(name))}');
    }
    if (gone.isNotEmpty) out.add('$label: removed ${_list(gone.map(name))}');
    // Round 1 numbers the section by rating as it is posted; taking it back
    // undoes that, and neither is a change of its own.
    final numbering = o.rounds.isEmpty != s.rounds.isEmpty;
    if (joined.isEmpty &&
        left.isEmpty &&
        !numbering &&
        jsonEncode(o.players) != jsonEncode(s.players)) {
      out.add(
        s.format == Format.ladder
            ? '$label: ${ladderMoves(o.players, s.players, name)}'
            : '$label: player order changed',
      );
    }

    for (final r in o.rounds.skip(s.rounds.length)) {
      out.add('$label round ${r.number} removed');
    }
    String challenge(Game g) =>
        '$label challenge ${name(g.white)} – ${name(g.black)}: ${g.outcome.label}';
    for (final r in s.rounds) {
      final prefix = '$label round ${r.number}';
      final old = _roundBefore(o, s, r);
      if (old == null) {
        // Entering a later quad result also saves the rounds before it.
        if (s.rounds.any((x) => _entered(x) && _onlyScheduled(o, s, x))) {
          continue;
        }
        // A ladder pairs no rounds: its games come one at a time.
        if (s.format == Format.ladder) {
          out.addAll(r.games.map(challenge));
          continue;
        }
        out.add(
          '$label round ${r.number} paired (${counted(r.games.length, 'board')}${r.byes.isEmpty ? '' : ', ${counted(r.byes.length, 'bye')}'})',
        );
        continue;
      }
      if (old.startedAt == null && r.startedAt != null) {
        out.add('$label round ${r.number} started');
      } else if (old.startedAt != null && r.startedAt == null) {
        out.add('$label round ${r.number} start cleared');
      }
      if (old.startedAt != null &&
          r.startedAt != null &&
          old.startedAt != r.startedAt) {
        out.add('$prefix start time ${value(old.startedAt!, r.startedAt!)}');
      }
      if (old.postedAt != r.postedAt) out.add('$prefix posting time changed');
      if (old.policy != r.policy) out.add('$prefix pairing policy changed');
      if (old.note != r.note) out.add('$prefix note ${quoted(r.note)}');
      if (_otherwiseChanged(old.toJson(), r.toJson(), _toldRound)) {
        out.add('$prefix other details changed');
      }
      final oldGames = {for (final g in old.games) g.id: g};
      final gameIds = r.games.map((g) => g.id).toSet();
      var repaired = 0;
      for (final g in r.games) {
        final x = oldGames[g.id];
        final pairing = '${name(g.white)} – ${name(g.black)}';
        if (x == null) {
          if (s.format == Format.ladder) {
            out.add(challenge(g));
          } else {
            repaired++;
          }
          continue;
        }
        if (x.white != g.white || x.black != g.black) {
          out.add(
            x.white == g.black && x.black == g.white
                ? '$prefix board ${g.board}: colors swapped ($pairing)'
                : '$prefix board ${g.board}: now $pairing',
          );
        } else if (x.board != g.board) {
          out.add('$prefix $pairing: board ${value(x.board, g.board)}');
        }
        if (x.outcome != g.outcome) {
          out.add(
            '$prefix board ${g.board} $pairing: ${value(x.outcome.label, g.outcome.label)}',
          );
        }
        if (x.leg != g.leg) {
          out.add('$prefix board ${g.board}: game leg ${value(x.leg, g.leg)}');
        }
        if (x.pairingAssumption != g.pairingAssumption) {
          out.add(
            '$prefix board ${g.board}: pairing assumption '
            '${value(x.pairingAssumption?.label ?? '(none)', g.pairingAssumption?.label ?? '(none)')}',
          );
        }
        if (x.pairingReason != g.pairingReason) {
          out.add(
            '$prefix board ${g.board}: pairing reason ${_short(g.pairingReason)}',
          );
        }
        if (x.note != g.note) {
          out.add('$prefix board ${g.board} note ${quoted(g.note)}');
        }
        if (x.prizeOutcome != g.prizeOutcome) {
          out.add(
            '$prefix board ${g.board}: result for prizes '
            '${value(x.prizeOutcome?.label ?? 'as played', g.prizeOutcome?.label ?? 'as played')}',
          );
        }
        if (x.adjudicated != g.adjudicated) {
          out.add(
            '$prefix board ${g.board}: '
            '${g.adjudicated ? 'marked adjudicated' : 'adjudicated mark removed'}',
          );
        }
        if (x.shortGame != g.shortGame) {
          out.add(
            '$prefix board ${g.board}: '
            '${g.shortGame ? 'marked as not rated by FIDE' : 'rated by FIDE again'}',
          );
        }
        if (x.whitePartner != g.whitePartner ||
            x.blackPartner != g.blackPartner) {
          out.add('$prefix board ${g.board}: partners changed');
        }
        if (_otherwiseChanged(x.toJson(), g.toJson(), _toldGame)) {
          out.add('$prefix board ${g.board}: other details changed');
        }
      }
      repaired += old.games.where((g) => !gameIds.contains(g.id)).length;
      if (repaired > 0) out.add('$prefix pairings edited');
      final oldByes = {for (final x in old.byes) x.player: x.points};
      final newByes = {for (final x in r.byes) x.player: x.points};
      for (final id in {...oldByes.keys, ...newByes.keys}) {
        if (oldByes[id] == newByes[id]) {
          final previous = old.byes.firstWhere((b) => b.player == id);
          final current = r.byes.firstWhere((b) => b.player == id);
          if (previous.reason != current.reason ||
              previous.allocated != current.allocated) {
            out.add('$prefix: ${name(id)} bye details changed');
          }
          continue;
        }
        out.add(
          newByes[id] == null
              ? '$prefix: ${name(id)} bye removed'
              : '$prefix: ${name(id)} bye (${scoreText(newByes[id]!)} pt)',
        );
      }
    }
  }
  if (after.transitions.length > before.transitions.length) {
    out.add('Recorded a section transfer');
  } else if (after.transitions.length < before.transitions.length) {
    out.add('Section transfer record removed');
  } else if (jsonEncode(before.transitions) != jsonEncode(after.transitions)) {
    out.add('Section transfer record changed');
  }
  if (before.sections.length == after.sections.length &&
      before.sections
          .map((s) => s.id)
          .toSet()
          .containsAll(after.sections.map((s) => s.id)) &&
      before.sections.map((s) => s.id).join('|') !=
          after.sections.map((s) => s.id).join('|')) {
    out.add('Section order changed');
  }
  out.addAll(boards);
  // Values that normally follow a change listed above, such as a round's
  // explanations, still say something when they are all that differs. Where
  // backups go is not part of the tournament, and no history move changes it.
  if (out.isEmpty && tournamentContent(before) != tournamentContent(after)) {
    out.add('Other event details changed');
  }
  return out;
}

/// A history row: what happened, in the TD's words, and where.
typedef HistoryStep = ({String title, String context});

/// Headline for one history step. A result entry or correction reads as the
/// game itself (players and score) with its section, round and board beneath,
/// instead of as a list of field changes.
HistoryStep summarizeStep(Event before, Event after) {
  final items = describeChanges(before, after, includePrevious: false);
  final results = <(Section, Round, Game, Game)>[];
  final challenges = <(Section, Game)>[];
  var reopenedFrom = 0;
  for (final s in after.sections) {
    final o = before.sections.where((x) => x.id == s.id).firstOrNull;
    if (o == null) continue;
    if (o.rounds.length > s.rounds.length) reopenedFrom = s.rounds.length + 1;
    for (final r in s.rounds) {
      final old = _roundBefore(o, s, r);
      final games = {for (final g in old?.games ?? <Game>[]) g.id: g};
      for (final g in r.games) {
        final x = games[g.id];
        if (x != null && x.outcome != g.outcome) results.add((s, r, x, g));
        if (x == null && s.format == Format.ladder) challenges.add((s, g));
      }
    }
  }
  if (results.length == 1) {
    final (s, r, x, g) = results.single;
    final pairing =
        '${_name(before, after, g.white)} – ${_name(before, after, g.black)}';
    return (
      title: g.outcome == Outcome.unreported
          ? '$pairing: result cleared'
          : '$pairing  ${g.outcome.label}',
      context: [
        '${s.name} · Round ${r.number} · Board ${g.board}',
        if (x.outcome != Outcome.unreported && g.outcome != Outcome.unreported)
          'was ${x.outcome.label}',
        if (reopenedFrom > 0) 'round $reopenedFrom onward unpaired',
      ].join(' · '),
    );
  }
  if (results.isEmpty && challenges.length == 1) {
    final (s, g) = challenges.single;
    return (
      title:
          '${_name(before, after, g.white)} – ${_name(before, after, g.black)}  ${g.outcome.label}',
      context: '${s.name} · Challenge',
    );
  }
  if (items.isEmpty) return (title: 'No visible change', context: '');
  final first = items.first;
  final colon = first.indexOf(': ');
  return (
    title: colon < 0 || colon + 2 >= first.length
        ? first
        : first.substring(0, colon + 2) +
              first[colon + 2].toUpperCase() +
              first.substring(colon + 3),
    context: items.length == 1
        ? ''
        : 'and ${items.length - 1} more ${items.length == 2 ? 'change' : 'changes'}',
  );
}

/// Play recorded in [from] that moving to [to] would take away, when that is
/// more than an ordinary undo: a round with play removed, a round start
/// cleared, or more than one result reverted. Undoing a single result entry
/// is routine and needs no warning, also when it was the first of a quad's
/// round: the round goes back to the schedule, where its boards still show.
List<String> playLost(Event from, Event to) {
  final out = <String>[];
  var results = 0, structural = false;
  for (final s in from.sections) {
    final target = to.sections.where((x) => x.id == s.id).firstOrNull;
    for (final r in s.rounds.where((r) => r.hasPlay)) {
      final other = target?.rounds
          .where((x) => x.number == r.number)
          .firstOrNull;
      final games = {for (final g in other?.games ?? <Game>[]) g.id: g};
      final lost = r.games
          .where(
            (g) =>
                g.outcome != Outcome.unreported &&
                games[g.id]?.outcome != g.outcome,
          )
          .length;
      final scheduled =
          other == null && target != null && _onlyScheduled(target, s, r);
      final removed = other == null && !scheduled;
      final start = r.startedAt != null && other?.startedAt == null && !removed;
      results += lost;
      structural |= removed || start;
      if (lost == 0 && !removed && !start) continue;
      out.add(
        '${s.name} round ${r.number}: ${[if (removed) 'the round is removed', if (lost > 0) '$lost ${lost == 1 ? 'result' : 'results'}', if (start) 'the round start'].join(', ')}',
      );
    }
  }
  return structural || results > 1 ? out : const [];
}

/// A selective reversal is offered only for a transaction that changed one
/// game's result. Pairing edits, imports, and reopen operations stay atomic.
({String gameId, Outcome outcome})? reversibleResult(
  Event before,
  Event after,
  Event current,
) {
  final oldGames = {for (final g in before.games) g.id: g};
  final changed = after.games
      .where((g) => oldGames[g.id]?.outcome != g.outcome)
      .toList();
  if (changed.length != 1) return null;
  final g = changed.single, old = oldGames[changed.single.id];
  if (old == null) return null;
  final normalized = before.copy(
    revision: after.revision,
    sections: [
      for (final s in before.sections)
        s.copy(
          rounds: [
            for (final r in s.rounds)
              r.copy(games: [for (final x in r.games) x.id == g.id ? g : x]),
          ],
        ),
    ],
  );
  if (normalized.encode() != after.encode()) return null;
  final live = current.games.where((x) => x.id == g.id).firstOrNull;
  if (live == null ||
      live.white != g.white ||
      live.black != g.black ||
      live.outcome != g.outcome ||
      live.leg != g.leg) {
    return null;
  }
  return (gameId: g.id, outcome: old.outcome);
}
