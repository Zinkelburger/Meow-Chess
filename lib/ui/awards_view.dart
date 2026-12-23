import 'package:flutter/material.dart';

import '../application/tournament_controller.dart';
import '../domain/model.dart';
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
  if (section.rounds.isEmpty) {
    return (text: 'Not started', done: false);
  }
  final last = section.rounds.last;
  final open = last.games.where((g) => !g.outcome.resolved).length;
  if (open > 0) {
    return (
      text:
          'Provisional · round ${last.number}: $open '
          '${open == 1 ? 'game' : 'games'} still playing',
      done: false,
    );
  }
  if (!section.finished) {
    return (
      text:
          'Provisional · after round ${last.number} of ${section.plannedRounds}',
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
  return 'paying ${payout.percent}%'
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
  });

  /// Stable while the winner is: the handed-out tick belongs to it.
  final String key;
  final String prize, award;

  /// Who receives it; empty when nobody does.
  final String winner;
  final int? points;

  /// The tie-break that decided it, how a tie shared the cash, or why
  /// nobody takes it.
  final String detail;

  /// The tie-breaks did not separate the tied players (34A): the director
  /// decides by lot.
  final bool lot;

  /// The same prize before anything is played: nobody holds it.
  AwardRow get undecided =>
      AwardRow(key: key, prize: prize, award: award, winner: '');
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
      : '${nameList(names)} left before playing half their games, so games '
            'against them do not count for prizes.';
}

/// How many players sharing a prize are named while play goes on.
const _sharersNamed = 8;

/// [section]'s awards in announced order: team prizes, then individual.
List<AwardRow> awardRows(Event event, Section section) {
  String player(String id) =>
      event.players.where((p) => p.id == id).firstOrNull?.name ?? id;
  final rows = <AwardRow>[];
  final teams = allocateTeamPrizes(event, section);
  for (final l in teams.lines) {
    final winner =
        l.trophyTeam ?? (l.cash.length == 1 ? l.cash.keys.single : null);
    rows.add(
      AwardRow(
        key: '${section.id}|${l.prize.id}|team:${winner ?? ''}',
        prize: l.prize.title,
        award: _award(l.prize, l.paidCents),
        winner:
            winner ??
            (l.cash.isEmpty ? '' : 'Shared: ${l.cash.keys.join(', ')}'),
        detail: l.cash.length > 1
            ? l.cash.entries
                  .map((c) => '${c.key} ${dollars(c.value)}')
                  .join(', ')
            : l.note,
      ),
    );
  }
  final a = allocatePrizes(event, section);
  if (!prizePlayStarted(section)) {
    return [
      ...rows.map((r) => r.undecided),
      for (final l in a.lines)
        AwardRow(
          key: '${section.id}|${l.prize.id}|',
          prize: l.prize.title,
          award: _award(l.prize, l.paidCents),
          winner: '',
        ),
    ];
  }
  final awards = {for (final w in a.awards) w.player.id: w};
  final done = awardsProgress(section).done;
  String shared(PrizeLine line) {
    // Early in the day most of the field is level; the names matter once
    // they are the ones being paid.
    if (!done && line.cash.length > _sharersNamed) {
      return 'Shared: ${line.cash.length} players so far';
    }
    return 'Shared: ${line.cash.keys.map((id) => reportName(line.names[id] ?? player(id))).join(', ')}';
  }

  String shares(PrizeLine line) {
    final amounts = line.cash.values.toSet();
    return amounts.length == 1
        ? '${dollars(amounts.single)} each'
        : line.cash.entries
              .map(
                (c) =>
                    '${line.names[c.key] ?? player(c.key)} ${dollars(c.value)}',
              )
              .join(', ');
  }

  for (final pool in a.pools) {
    // A tie that pooled several prizes is paid once, so it is one row; the
    // trophies among them still go to one player each, on their own rows.
    if (pool.length > 1) {
      final first = pool.first;
      final holder = awards[first.cash.keys.firstOrNull];
      rows.add(
        AwardRow(
          key: '${section.id}|${pool.map((l) => l.prize.id).join('+')}|',
          prize: pool.map((l) => l.prize.title).join(' + '),
          award: dollars(pool.fold(0, (sum, l) => sum + l.paidCents)),
          winner: shared(first),
          points: holder == null || holder.placing.isNotEmpty
              ? null
              : holder.points,
          detail: [
            if (holder != null && holder.placing.isNotEmpty) holder.placing,
            shares(first),
          ].join(' · '),
        ),
      );
    }
    for (final l in pool) {
      if (pool.length > 1 && !l.prize.trophy) continue;
      // A bughouse partnership wins as one and is named as a pair.
      String name(String id) => l.names[id] ?? player(id);
      final cash = pool.length > 1
          ? const <MapEntry<String, int>>[]
          : l.cash.entries.toList();
      final winner =
          l.trophyWinner ?? (cash.length == 1 ? cash.single.key : null);
      final divided = winner == null && cash.isNotEmpty;
      final holder = awards[winner ?? (divided ? cash.first.key : null)];
      // A knockout or a ladder places by the bracket or the ladder, not by
      // points, so the row says the placing instead of a score.
      final placing = holder?.placing ?? '';
      rows.add(
        AwardRow(
          key: '${section.id}|${l.prize.id}|${winner ?? ''}',
          prize: l.prize.title,
          award: pool.length > 1 ? l.prize.award : _award(l.prize, l.paidCents),
          winner: winner != null
              ? reportName(name(winner))
              : divided
              ? shared(l)
              : '',
          points: placing.isEmpty ? holder?.points : null,
          detail: [
            if (placing.isNotEmpty) placing,
            if (l.trophyNote.isNotEmpty) l.trophyNote,
            // The cash of a trophy prize can go to a tie the trophy did not.
            if (divided)
              shares(l)
            else if (cash.length > 1 ||
                (cash.isNotEmpty && winner != cash.first.key))
              cash.map((c) => '${name(c.key)} ${dollars(c.value)}').join(', '),
            if (winner == null && !divided && l.note.isNotEmpty) l.note,
          ].join(' · '),
          lot: l.trophyNote.contains('decide by lot'),
        ),
      );
    }
  }
  return rows;
}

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

const _handedOut = 'awards-handed-out';

/// Where the awards stand, in the few words Export opens with: how many are
/// still to hand out, or what they wait for.
String awardsSummary(TournamentController c) {
  final e = c.event!;
  final prized = [
    for (final s in _awardSections(e))
      if (s.prizes.list.isNotEmpty) s,
  ];
  if (prized.isEmpty) return 'No prizes yet';
  final done = prized.where((s) => awardsProgress(s).done).toList();
  if (done.isEmpty) return 'Waiting for the last results';
  final handed = c.workspaceState.readMap(_handedOut);
  final won = [
    for (final s in done)
      for (final r in _rowsOf(e, s))
        if (r.winner.isNotEmpty) r,
  ];
  final open = won.where((r) => handed[r.key] != true).length;
  final waiting = done.length < prized.length;
  return [
    if (open > 0)
      '$open to hand out'
    else if (won.isEmpty)
      'Nothing to hand out'
    else
      waiting ? 'All handed out so far' : 'All handed out',
    if (waiting) 'other sections still playing',
  ].join(' · ');
}

String _award(Prize p, int paidCents) => [
  if (p.award.isNotEmpty) p.award,
  if (p.cents > 0) dollars(paidCents),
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

  void tick(String key, bool on) {
    setState(() {
      final next = Map<String, dynamic>.of(handed)..remove(key);
      if (on) next[key] = true;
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
    final e = c.event!, theme = Theme.of(context);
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
    final e = c.event!;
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
    if (rows.isEmpty) {
      return upset == null
          ? heading
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [heading, upset],
            );
    }
    final ticks = handed;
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
                  ticked: ticks[r.key] == true,
                ),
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

  Widget _row(
    BuildContext context,
    Section s,
    AwardRow r, {
    required bool first,
    required bool ticked,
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
    final detail = nobody || r.detail.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r.lot) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.error_outline,
                      size: 16,
                      color: attention,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    r.detail,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: r.lot ? FontWeight.w600 : null,
                      color: r.lot ? attention : colors.onSurfaceVariant,
                      fontFeatures: tabular,
                    ),
                  ),
                ),
              ],
            ),
          );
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
    final check = PlainCheckbox(
      key: ValueKey('handed-${r.key}'),
      label: 'Handed out: ${r.prize} to ${r.winner}',
      value: ticked,
      onChanged: (v) => tick(r.key, v == true),
    );
    return Container(
      key: ValueKey('award-${r.key}'),
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: ticked ? colors.surfaceContainerLow : null,
        border: first
            ? null
            : Border(
                top: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
      ),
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
                        children: [prize, award],
                      ),
                      winner,
                      ?detail,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                points,
                if (!nobody) ...[const SizedBox(width: 12), check],
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 136 * scale, child: prize),
              SizedBox(width: 104 * scale, child: award),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [winner, ?detail],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(width: 64 * scale, child: points),
              const SizedBox(width: 16),
              SizedBox(
                width: 120 * scale,
                child: nobody
                    ? null
                    : Row(
                        children: [
                          check,
                          const SizedBox(width: 6),
                          Flexible(
                            child: ExcludeSemantics(
                              child: GestureDetector(
                                onTap: () => tick(r.key, !ticked),
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: Text(
                                    'Handed out',
                                    style: muted.copyWith(fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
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
