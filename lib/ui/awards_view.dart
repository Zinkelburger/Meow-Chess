import 'package:flutter/material.dart';

import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/pairing.dart' show hasFixedQuadSchedule;
import '../domain/prizes.dart';
import '../domain/standings.dart';
import '../domain/team_standings.dart';
import '../domain/upsets.dart';
import '../infrastructure/reports.dart' show ReportKind, reportName;
import 'membership_style.dart' show attentionColor;
import 'panels.dart' show Dock, showPrint;
import 'player_format.dart' show halves;
import 'prize_panel.dart';
import 'theme.dart';

/// Where [section] stands for its awards, in words: still to play, still
/// playing, or final. [done] is true once every planned round has every
/// result, so the awards can be handed out.
({String text, bool done}) awardsProgress(Section section) {
  final rounds = [...section.rounds];
  if (hasFixedQuadSchedule(section)) {
    // A quad's coming rounds are listed before anyone plays them.
    while (rounds.isNotEmpty && !rounds.last.complete && !rounds.last.hasPlay) {
      rounds.removeLast();
    }
  }
  if (rounds.isEmpty) {
    return (text: 'Not started', done: false);
  }
  final playing = rounds.where((r) => !r.complete).firstOrNull;
  if (playing != null) {
    final open = playing.games.where((g) => !g.outcome.resolved).length;
    return (
      text:
          'Provisional · round ${playing.number}: $open '
          '${open == 1 ? 'game' : 'games'} still playing',
      done: false,
    );
  }
  if (!section.finished) {
    return (
      text:
          'Provisional · after round ${rounds.last.number} of '
          '${section.plannedRounds}',
      done: false,
    );
  }
  return (text: 'Final', done: true);
}

/// Why [section] pays less than announced, or null when it pays in full: a
/// player holding the flyer will ask.
String? reducedPrizes(Event event, Section section) {
  final payout = PrizePayout.of(event, section);
  if (!payout.reduced ||
      !section.prizes.list.any((p) => p.cents > 0 && !p.guaranteed)) {
    return null;
  }
  return 'paying ${payout.paying}'
      '${payout.atMinimum ? ', the least allowed' : ''}: '
      '${payout.entries} entries of the ${payout.basedOn} the prizes were '
      'based on';
}

/// One award as the announcer reads it: the prize, who takes it, what it
/// is, and the score that won it.
class AwardRow {
  const AwardRow({
    required this.key,
    required this.prize,
    required this.award,
    required this.winner,
    this.points,
    this.detail = '',
    this.lot = false,
    this.again = false,
  });

  /// Names the prize, the winner and the award: the handed-out tick belongs
  /// to all three, so it goes when any of them changes.
  final String key;
  final String prize, award;

  /// Who receives it; empty when nobody does.
  final String winner;
  final int? points;

  /// The tie-break that decided it, the cash a tie shared, or why nobody
  /// takes it.
  final String detail;

  /// The tie-breaks did not separate the tied players (34A): the director
  /// decides by lot.
  final bool lot;

  /// Another winner of the prize the row above names.
  final bool again;
}

/// Why [section]'s prizes can go to somebody its crosstable does not show
/// first, or null when nothing was set aside: games against a player who left
/// a quad or round robin before playing half their games do not count.
String? leftEarly(Event event, Section section) {
  if (!section.players.any((id) => event.player(id).withdrawn)) return null;
  final counted = {
    for (final row in standings(event, section, forPrizes: true)) row.player.id,
  };
  final names = [
    for (final id in section.players)
      if (!counted.contains(id) &&
          section.rounds
              .expand((r) => r.games)
              .any(
                (g) => g.outcome.resolved && (g.white == id || g.black == id),
              ))
        reportName(event.player(id).name),
  ];
  return names.isEmpty
      ? null
      : '${names.join('; ')} left before playing half their games, so games '
            'against them do not count for prizes.';
}

/// How many players sharing a prize are named while play goes on.
const _sharersNamed = 8;

/// A prize and who takes it, whether players or teams compete for it.
typedef _Won = ({
  Prize prize,
  int? paid,
  Map<String, int> cash,
  String? trophy,
  String trophyNote,
  String note,
});

/// [section]'s awards in announced order: team prizes, then individual. Each
/// winner has a row with what they alone receive, as each collects it alone.
List<AwardRow> awardRows(Event event, Section section) {
  final rows = <AwardRow>[];
  final teams = allocateTeamPrizes(event, section);
  final a = allocatePrizes(event, section);
  void nobody(Prize p, int? paid, [String why = '']) => rows.add(
    AwardRow(
      key: '${section.id}|${p.id}|',
      prize: p.title,
      award: _award(p, paid),
      winner: '',
      detail: why,
    ),
  );
  if (!prizePlayStarted(section)) {
    for (final l in teams.lines) {
      nobody(l.prize, l.paidCents);
    }
    for (final l in a.lines) {
      nobody(l.prize, l.paidCents);
    }
    return rows;
  }
  final done = awardsProgress(section).done;

  /// The rows of one prize, or of several that a tie pooled: that cash is
  /// paid once, and the trophies among them have rows of their own.
  void add(
    List<_Won> pool,
    String Function(String id) name, [
    Map<String, PlayerAward> awards = const {},
  ]) {
    final alone = pool.length == 1 ? pool.single : null;
    final cash = {for (final w in pool) ...w.cash};
    final total = dollars(cash.values.fold(0, (sum, c) => sum + c));
    final key = '${section.id}|${pool.map((w) => w.prize.id).join('+')}';
    final prize = pool.map((w) => w.prize.title).join(' + ');
    // Early in the day most of the field is level; the names matter once
    // they are the ones being paid.
    final crowd = !done && cash.length > _sharersNamed;
    final winners = {?alone?.trophy, if (!crowd) ...cash.keys};
    if (alone != null && winners.isEmpty && !crowd) {
      nobody(alone.prize, alone.paid, alone.note);
    }
    for (final (i, id) in winners.indexed) {
      final trophy = id == alone?.trophy;
      final award = [
        if (trophy) alone!.prize.award,
        if (cash[id] case final cents?) dollars(cents),
      ].join(' + ');
      // A knockout or a ladder places by the bracket or the ladder, not by
      // points, so the row says the placing instead of a score.
      final placing = awards[id]?.placing ?? '';
      rows.add(
        AwardRow(
          key: '$key|$id|$award',
          prize: prize,
          award: award,
          winner: name(id),
          points: placing.isEmpty ? awards[id]?.points : null,
          detail: [
            if (placing.isNotEmpty) placing,
            if (trophy && alone!.trophyNote.isNotEmpty) alone.trophyNote,
            // Everyone who reaches a points prize takes all of it.
            if (cash.length > 1 &&
                id == cash.keys.first &&
                pool.first.prize.kind != PrizeKind.points)
              '$total shared by ${cash.length}',
          ].join(' · '),
          lot: trophy && alone!.trophyNote.contains('decide by lot'),
          again: i > 0,
        ),
      );
    }
    if (crowd) {
      rows.add(
        AwardRow(
          key: '$key|',
          prize: prize,
          award: total,
          winner: '',
          detail: '${cash.length} players so far',
          again: winners.isNotEmpty,
        ),
      );
    }
    if (alone != null) return;
    for (final w in pool.where((w) => w.prize.trophy)) {
      add(
        [
          (
            prize: w.prize,
            paid: null,
            cash: const {},
            trophy: w.trophy,
            trophyNote: w.trophyNote,
            note: w.note,
          ),
        ],
        name,
        awards,
      );
    }
  }

  final listed = <String>{};
  for (final first in teams.lines) {
    if (listed.contains(first.prize.id)) continue;
    final pool = {first.prize.id, ...first.pooledWith};
    listed.addAll(pool);
    add([
      for (final l in teams.lines)
        if (pool.contains(l.prize.id))
          (
            prize: l.prize,
            paid: l.paidCents,
            cash: l.cash,
            trophy: l.trophyTeam,
            trophyNote: '',
            note: l.note,
          ),
    ], (team) => team);
  }
  final awards = {for (final w in a.awards) w.player.id: w};
  for (final pool in a.pools) {
    // A bughouse partnership wins as one and is named as a pair.
    final names = {for (final l in pool) ...l.names};
    add(
      [
        for (final l in pool)
          (
            prize: l.prize,
            paid: l.paidCents,
            cash: l.cash,
            trophy: l.trophyWinner,
            trophyNote: l.trophyNote,
            note: l.note,
          ),
      ],
      (id) => reportName(names[id] ?? _playerName(event, id)),
      awards,
    );
  }
  return rows;
}

String _playerName(Event event, String id) =>
    event.players.where((p) => p.id == id).firstOrNull?.name ?? id;

/// The awards of each section, worked out once per saved event: the page
/// rebuilds for ticks, scrolling and panel changes that leave them alone.
final _awardRows = Expando<Map<String, List<AwardRow>>>('award rows');
List<AwardRow> _rowsOf(Event e, Section s) => (_awardRows[e] ??= {})[s.id] ??=
    s.prizes.list.isEmpty ? const [] : awardRows(e, s);

/// The sections that can have awards.
List<Section> _awardSections(Event e) => [
  for (final s in e.sections)
    if (s.players.isNotEmpty && !s.sideGames) s,
];

/// Where the event file keeps the ticks: each row's key, with what was handed
/// to whom in words. Older versions kept `true` under a key without the
/// amount, or without the names for a shared prize.
const _handedOut = 'awards-handed-out';

/// Whether [r] is ticked as handed out, as it stands now.
bool _isHanded(Map<String, dynamic> ticks, AwardRow r) =>
    ticks[r.key] is String;

/// Whose tick [key] is, within its section. See [AwardRow.key].
String _personOf(String key) => key.split('|').elementAtOrNull(2) ?? '';

/// What the tick [key] handed over, as its row said it.
String _awardOf(String key) => key.split('|').skip(3).join('|');

/// What one person was handed in a section and the list does not give them any
/// more. [person] is empty for ticks from an older version, listed together.
typedef _Before = ({List<String> keys, String person, String text, String why});

/// The ticks among [ticks] that no award of [s] answers to now: a correction
/// or a changed prize moved the award, so money may be owed either way.
/// [settled] holds those already put right on this page.
List<_Before> _handedBefore(
  Event e,
  Section s,
  Map<String, dynamic> ticks, [
  Map<String, dynamic> settled = const {},
]) {
  final now = {for (final r in _rowsOf(e, s)) r.key};
  final old = <String, String>{}, changed = <String, Map<String, String>>{};
  for (final from in [ticks, settled]) {
    final people = <String, Map<String, String>>{};
    for (final MapEntry(:key, :value) in from.entries) {
      if (!key.startsWith('${s.id}|')) continue;
      if (value is! String) {
        final [_, prizes, winner, ...] = [...key.split('|'), '', ''];
        final to = winner.startsWith('team:')
            ? winner.substring(5)
            : _playerName(e, winner);
        old[key] = [
          [
            for (final id in prizes.split('+'))
              s.prizes.list.where((p) => p.id == id).firstOrNull?.title ??
                  'a prize since removed',
          ].join(' + '),
          if (to.isNotEmpty) 'to $to',
        ].join(' ');
      } else if (!now.contains(key)) {
        (people[_personOf(key)] ??= {})[key] = value;
      }
    }
    // Somebody with an award to settle has not settled it, whatever they
    // settled before it changed once more.
    for (final MapEntry(:key, :value) in people.entries) {
      changed.putIfAbsent(key, () => value);
    }
  }
  return [
    // In an order of their own, so settling one moves none of them.
    ...[
      for (final MapEntry(key: person, value: had) in changed.entries)
        (
          keys: [...had.keys]..sort(),
          person: person,
          text: [
            for (final key in had.keys.skip(1)) _awardOf(key),
            had.values.first,
          ].join(' + '),
          why: 'This award has changed. Get it back, then tick Settled.',
        ),
    ]..sort((a, b) => a.keys.first.compareTo(b.keys.first)),
    if (old.isNotEmpty)
      (
        keys: [...old.keys],
        person: '',
        text: old.values.join('; '),
        why:
            'Ticked in an earlier version, which did not keep the amounts. '
            'Tick the awards above that were handed out, then tick Settled.',
      ),
  ];
}

/// The cash in the award of [key], and what else it is, named with its prize.
({int cents, String? item}) _worth(Section s, String key) {
  final parts = _awardOf(key).split(' + ');
  final cash = RegExp(r'^\$([\d,]+)(?:\.(\d\d))?$').firstMatch(parts.last);
  if (cash != null) parts.removeLast();
  final item = parts.join(' + '), prize = key.split('|')[1];
  return (
    cents: cash == null
        ? 0
        : int.parse(cash[1]!.replaceAll(',', '')) * 100 +
              int.parse(cash[2] ?? '0'),
    item: item.isEmpty
        ? null
        : s.prizes.list
                  .where((p) => p.id == prize)
                  .firstOrNull
                  ?.copy(item: item)
                  .awardTitle ??
              item,
  );
}

/// What somebody who was handed [had] and is due [due] gives back or gets.
String _difference(Section s, Iterable<String> had, Iterable<String> due) {
  ({int cents, List<String> items, String text}) sum(Iterable<String> keys) {
    final worth = [for (final key in keys) _worth(s, key)];
    final cents = worth.fold(0, (sum, w) => sum + w.cents);
    final items = [for (final w in worth) ?w.item];
    return (
      cents: cents,
      items: items,
      text: [...items, if (cents > 0) dollars(cents)].join(' + '),
    );
  }

  final before = sum(had), now = sum(due);
  final more = now.cents - before.cents;
  final back = [
    for (final item in before.items)
      if (!now.items.contains(item)) 'the $item',
    if (more < 0) dollars(-more),
  ];
  final give = [
    for (final item in now.items)
      if (!before.items.contains(item)) 'the $item',
    if (more > 0) '${dollars(more)} more',
  ];
  final change = [
    if (back.isNotEmpty) 'get back ${back.join(' and ')}',
    if (give.isNotEmpty) 'hand over ${give.join(' and ')}',
  ].join(', ');
  return 'Had ${before.text}, now due ${now.text}: '
      '${change.isEmpty ? 'nothing to pay or get back' : change}.';
}

/// Whether an award that was handed out, in section [sectionId] or anywhere,
/// has changed since and is not settled.
bool handedOutChanged(TournamentController c, {String? sectionId}) {
  final e = c.pairingEvent, ticks = c.workspaceState.readMap(_handedOut);
  return ticks.isNotEmpty &&
      _awardSections(e).any(
        (s) =>
            (sectionId == null || s.id == sectionId) &&
            _handedBefore(e, s, ticks).any((b) => b.person.isNotEmpty),
      );
}

/// Whether anything is ticked as handed out.
bool anyHandedOut(TournamentController c) =>
    c.workspaceState.readMap(_handedOut).isNotEmpty;

/// Where the awards stand, in the few words Export opens with: how many people
/// are still to be handed something, or what they wait for. Somebody whose
/// award changed is to settle, and not counted again for what is due now.
String awardsSummary(TournamentController c) {
  final e = c.pairingEvent;
  final prized = [
    for (final s in _awardSections(e))
      if (s.prizes.list.isNotEmpty) s,
  ];
  final handed = c.workspaceState.readMap(_handedOut);
  final settling = {
    for (final s in _awardSections(e))
      for (final b in _handedBefore(e, s, handed)) (s.id, b.person),
  };
  final done = prized.where((s) => awardsProgress(s).done).toList();
  if (settling.isEmpty) {
    if (prized.isEmpty) return 'No prizes yet';
    if (done.isEmpty) return 'Waiting for the last results';
  }
  final won = [
    for (final s in done)
      for (final r in _rowsOf(e, s))
        if (r.winner.isNotEmpty) (r, (s.id, _personOf(r.key))),
  ];
  final open = {
    for (final (r, person) in won)
      if (!_isHanded(handed, r) && !settling.contains(person)) person,
  }.length;
  final waiting = done.length < prized.length;
  return [
    if (settling.isNotEmpty) '${settling.length} to settle',
    if (open > 0)
      '$open to hand out'
    else if (settling.isEmpty)
      won.isEmpty
          ? 'Nothing to hand out'
          : waiting
          ? 'All handed out so far'
          : 'All handed out',
    if (waiting)
      done.isEmpty ? 'still playing' : 'other sections still playing',
  ].join(' · ');
}

/// What [p] is, with its cash unless [paidCents] is null.
String _award(Prize p, int? paidCents) => [
  if (p.award.isNotEmpty) p.award,
  if (p.cents > 0 && paidCents != null) dollars(paidCents),
].join(' + ');

/// The end of the day on one page: every section's awards in announced
/// order, who takes each one, and a tick as each is handed out. Lives on
/// Export, below the rating report.
class AwardsBoard extends StatefulWidget {
  const AwardsBoard({
    required this.controller,
    this.heading,
    this.onHanded,
    super.key,
  });
  final TournamentController controller;

  /// Takes the focus when Export jumps here.
  final FocusNode? heading;

  /// Called after an award is ticked or unticked.
  final VoidCallback? onHanded;
  @override
  State<AwardsBoard> createState() => _AwardsBoardState();
}

class _AwardsBoardState extends State<AwardsBoard> {
  TournamentController get c => widget.controller;

  Map<String, dynamic> get handed => c.workspaceState.readMap(_handedOut);

  /// The ticks settled since the page opened. They stay in place until it is
  /// left, so a wrong click can be taken back and nothing moves.
  final settled = <String, dynamic>{};

  /// The awards ticked by settling what their winners had before.
  final settledWith = <String>{};

  void tick(AwardRow r, bool on) => _save((next) {
    settled.remove(r.key);
    next.remove(r.key);
    if (on) next[r.key] = '${r.award} to ${r.winner}';
  });

  /// Puts [before] right, and with it the awards [due] to the same person.
  void settle(_Before before, List<AwardRow> due, bool on) => _save((next) {
    // What they settled earlier is not part of what they have now.
    if (on && before.person.isNotEmpty) {
      settled.removeWhere((key, _) => _personOf(key) == before.person);
    }
    for (final r in due) {
      if (on) {
        next[r.key] = '${r.award} to ${r.winner}';
        settledWith.add(r.key);
      } else {
        next.remove(r.key);
        settledWith.remove(r.key);
      }
    }
    final from = on ? next : settled, to = on ? settled : next;
    for (final key in before.keys) {
      if (from.remove(key) case final value?) to[key] = value;
    }
  });

  void _save(void Function(Map<String, dynamic> ticks) change) {
    setState(() {
      final next = Map<String, dynamic>.of(handed);
      change(next);
      c.workspaceState.writeMap(_handedOut, next);
    });
    widget.onHanded?.call();
  }

  void editPrizes(Section s) {
    final dock = Dock.maybeOf(context);
    dock?.show(
      'prizes-${s.id}',
      PrizeTablePanel(
        key: ValueKey('prizes-${s.id}'),
        controller: c,
        sectionId: s.id,
        onClose: dock.close,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // As Pairings counts them: a quad's last games can be decided by
    // withdrawals alone, and those rounds are never posted.
    final e = c.pairingEvent, theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final sections = _awardSections(e);
    final prized = [
      for (final s in sections)
        if (s.prizes.list.isNotEmpty) s,
    ];
    final allDone =
        prized.isNotEmpty && prized.every((s) => awardsProgress(s).done);
    return Column(
      key: const ValueKey('awards'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            JobHeading('Awards', focusNode: widget.heading),
            // Its room is kept, so the first prize moves nothing below it.
            Visibility(
              visible: prized.isNotEmpty,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: OutlinedButton.icon(
                key: const ValueKey('print-prizes'),
                onPressed: () => showPrint(context, e, kind: ReportKind.prizes),
                icon: const Icon(Icons.print_outlined, size: 18),
                label: const Text('Print awards sheet'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          prized.isEmpty
              ? 'No prizes yet. Add each section’s prizes as announced; '
                    'winners appear here as results come in.'
              : allDone
              ? 'Final. Ties for a trophy or medal are decided by tie-breaks.'
              : 'Results are still coming in, so winners can change. '
                    'Ties for a trophy or medal are decided by tie-breaks.',
          key: const ValueKey('awards-state'),
          style: muted,
        ),
        for (final s in sections) ...[
          const SizedBox(height: 20),
          _section(context, s),
        ],
      ],
    );
  }

  Widget _section(BuildContext context, Section s) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final e = c.pairingEvent;
    final rows = _rowsOf(e, s);
    final progress = awardsProgress(s);
    final cut = rows.isEmpty ? null : reducedPrizes(e, s);
    final heading = Wrap(
      spacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          s.name,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        Text(
          rows.isEmpty ? 'No prizes yet' : [progress.text, ?cut].join(' · '),
          key: ValueKey('awards-progress-${s.id}'),
          style: muted.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        TextButton(
          key: ValueKey('edit-prizes-${s.id}'),
          onPressed: Dock.maybeOf(context) == null ? null : () => editPrizes(s),
          child: Text(rows.isEmpty ? 'Add prizes…' : 'Prizes…'),
        ),
      ],
    );
    // For an upset prize the director announced: the table does not award
    // it, so the board only says who it would be.
    final upsets = biggestUpsets(e, s);
    final upset = upsets.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SelectableText(
              'Biggest upset: ${upsets.map((u) => u.text).join('; ')}.',
              key: ValueKey('awards-upset-${s.id}'),
              style: muted,
            ),
          );
    final ticks = handed;
    final before = _handedBefore(e, s, ticks, settled);
    // Somebody due an award now has one row for that and what they had; one
    // due nothing has a row at the end.
    final both = <String, ({_Before before, List<AwardRow> due})>{};
    final owing = <_Before>[];
    for (final b in before) {
      final done = b.keys.every(settled.containsKey);
      final due = [
        if (b.person.isNotEmpty)
          for (final r in rows)
            if (r.winner.isNotEmpty &&
                _personOf(r.key) == b.person &&
                (done
                    ? settledWith.contains(r.key) && _isHanded(ticks, r)
                    : !_isHanded(ticks, r)))
              r,
      ];
      if (due.isEmpty) owing.add(b);
      for (final r in due) {
        both[r.key] = (before: b, due: due);
      }
    }
    if (rows.isEmpty && before.isEmpty) {
      return upset == null
          ? heading
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [heading, upset],
            );
    }
    final early = leftEarly(e, s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        const SizedBox(height: 4),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colors.surfaceContainerLowest,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, r) in rows.indexed)
                _row(
                  context,
                  s,
                  r,
                  first: i == 0,
                  ticked: _isHanded(ticks, r),
                  settling: both[r.key],
                ),
              for (final (i, b) in owing.indexed)
                _beforeRow(context, b, first: rows.isEmpty && i == 0),
            ],
          ),
        ),
        if (early != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SelectableText(
              early,
              key: ValueKey('awards-left-${s.id}'),
              style: muted,
            ),
          ),
        ?upset,
      ],
    );
  }

  /// What a row looks like around its words. [divided] draws the line that
  /// parts it from the row above.
  Widget _frame({
    required Key key,
    required bool divided,
    required bool filled,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: key,
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: filled ? colors.surfaceContainerLow : null,
        border: divided
            ? Border(
                top: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
              )
            : null,
      ),
      child: child,
    );
  }

  /// A tick and its word, which can be clicked too.
  Widget _tick({
    required Key key,
    required String word,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool worded = true,
  }) {
    final check = PlainCheckbox(
      key: key,
      label: '$word: $label',
      value: value,
      onChanged: (v) => onChanged(v == true),
    );
    if (!worded) return check;
    return Row(
      children: [
        check,
        const SizedBox(width: 6),
        Flexible(
          child: ExcludeSemantics(
            child: GestureDetector(
              onTap: () => onChanged(!value),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text(
                  word,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Money or a trophy that went to someone the list no longer gives it to.
  Widget _beforeRow(BuildContext context, _Before b, {required bool first}) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final attention = attentionColor(colors);
    final done = b.keys.every(settled.containsKey);
    return _frame(
      key: ValueKey('handed-before-${b.keys.first}'),
      divided: !first,
      filled: done,
      child: Row(
        children: [
          Icon(
            Icons.error_outline,
            size: 18,
            color: done ? colors.onSurfaceVariant : attention,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Was handed out: ${b.text}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: done ? colors.onSurfaceVariant : attention,
                    decoration: done ? TextDecoration.lineThrough : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  b.why,
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 120 * scale,
            child: _tick(
              key: ValueKey('settled-${b.keys.first}'),
              word: 'Settled',
              label: b.text,
              value: done,
              onChanged: (on) => settle(b, const [], on),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    Section s,
    AwardRow r, {
    required bool first,
    required bool ticked,
    ({_Before before, List<AwardRow> due})? settling,
  }) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final tabular = const [FontFeature.tabularFigures()];
    final attention = attentionColor(colors);
    final nobody = r.winner.isEmpty;
    final muted = TextStyle(color: colors.onSurfaceVariant);
    final prize = Text(
      r.prize,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        fontFeatures: tabular,
      ),
    );
    final award = Text(r.award, style: muted);
    final winner = Text(
      nobody
          ? !prizePlayStarted(s)
                ? 'After the last round'
                : r.detail.isNotEmpty
                ? r.detail
                : 'Nobody eligible yet'
          : r.winner,
      style: nobody
          ? muted
          : TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              decoration: ticked ? TextDecoration.lineThrough : null,
              decorationColor: colors.onSurfaceVariant,
            ),
    );
    Widget? line(String text, {Color? warn}) => nobody || text.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (warn != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Icons.error_outline, size: 16, color: warn),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: warn == null ? null : FontWeight.w600,
                      color: warn ?? colors.onSurfaceVariant,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ],
            ),
          );
    final detail = line(r.detail, warn: r.lot ? attention : null);
    // What the person had before, once, on the first of their awards.
    final had = settling != null && identical(settling.due.first, r)
        ? line(
            _difference(s, settling.before.keys, [
              for (final x in settling.due) x.key,
            ]),
            warn: ticked ? colors.onSurfaceVariant : attention,
          )
        : null;
    final points = Text.rich(
      TextSpan(
        children: [
          if (r.points != null) ...[
            TextSpan(
              text: halves(r.points!),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFeatures: tabular,
              ),
            ),
            TextSpan(
              // Half-points: 2 is one point.
              text: r.points == 2 ? ' pt' : ' pts',
              style: muted.copyWith(fontSize: 12),
            ),
          ],
        ],
      ),
      textAlign: TextAlign.right,
    );
    Widget check({required bool worded}) => _tick(
      key: ValueKey('handed-${r.key}'),
      word: settling == null ? 'Handed out' : 'Settled',
      label: '${r.prize} to ${r.winner}',
      value: ticked,
      onChanged: (on) => settling == null
          ? tick(r, on)
          : settle(settling.before, settling.due, on),
      worded: worded,
    );
    return _frame(
      key: ValueKey('award-${r.key}'),
      // The winners of one prize stand together under its name.
      divided: !first && !r.again,
      filled: ticked,
      child: LayoutBuilder(
        builder: (context, box) {
          // Beside an open side panel the columns stack: the prize and its
          // award above the winner, the tick without its words.
          if (box.maxWidth < 600 * scale) {
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [if (!r.again) prize, award],
                      ),
                      winner,
                      ?detail,
                      ?had,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                points,
                if (!nobody) ...[
                  const SizedBox(width: 12),
                  check(worded: false),
                ],
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 136 * scale, child: r.again ? null : prize),
              SizedBox(width: 104 * scale, child: award),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [winner, ?detail, ?had],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(width: 64 * scale, child: points),
              const SizedBox(width: 16),
              SizedBox(
                width: 120 * scale,
                child: nobody ? null : check(worded: true),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The title of one of Export's jobs. Jumping to the job puts the focus
/// here, with a ring to show it even when nothing had to scroll, and Tab
/// goes on to the job's first control.
class JobHeading extends StatelessWidget {
  const JobHeading(this.text, {this.focusNode, super.key});
  final String text;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = Semantics(
      header: true,
      child: Text(text, style: theme.textTheme.titleLarge),
    );
    if (focusNode case final node?) {
      return Focus(
        focusNode: node,
        skipTraversal: true,
        child: ListenableBuilder(
          listenable: node,
          builder: (context, child) => CustomPaint(
            foregroundPainter: node.hasPrimaryFocus
                ? _RingPainter(focusRing(theme.colorScheme))
                : null,
            child: child,
          ),
          child: title,
        ),
      );
    }
    return title;
  }
}

/// The focus ring, drawn outside the title so nothing makes room for it.
class _RingPainter extends CustomPainter {
  const _RingPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      const EdgeInsets.symmetric(
        horizontal: 6,
        vertical: 3,
      ).inflateRect(Offset.zero & size),
      const Radius.circular(4),
    ),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = focusRingWidth
      ..color = color,
  );
  @override
  bool shouldRepaint(_RingPainter old) => old.color != color;
}
