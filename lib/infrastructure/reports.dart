import 'dart:math';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../domain/eligibility.dart';
import '../domain/fide.dart';
import '../domain/model.dart';
import '../domain/pairing.dart';
import '../domain/prizes.dart';
import '../domain/knockout.dart';
import '../domain/ladder.dart';
import '../domain/round_facts.dart';
import '../domain/scheveningen.dart';
import '../domain/standings.dart';
import '../domain/team_standings.dart';
import '../domain/us_chess.dart' hide reportName;
import 'result_slips.dart';

export '../domain/round_facts.dart';

enum ReportKind {
  packet,
  pairings,

  /// One slip for each board still to finish, to mark, sign and hand in.
  slips,
  standings,
  crosstable,
  wallChart,
  sections,
  prizes,
  conditions,
}

/// The section [round] belongs to in [event], when it is one of its posted
/// rounds.
Section? _sectionOf(Event event, Round round) => event.sections
    .where((s) => s.rounds.any((r) => identical(r, round)))
    .firstOrNull;

/// Where [playerId] played [round] of [section]: that round itself, or the
/// same round of the section they were in then ([roundPlayed]).
(Section?, Round) _playedIn(
  Event event,
  Section? section,
  Round round,
  String playerId,
) {
  final s = section ?? _sectionOf(event, round);
  final at = s == null ? null : roundPlayed(event, s, round.number, playerId);
  return at == null ? (s, round) : (at.section, at.round);
}

/// A player's result, stable opponent number, and color. Both print and text
/// reports use this representation; a bye is distinct from an unplayed cell.
/// [section] is the one [round] belongs to; it is looked up in [event] when
/// not given, for the value of a full-point bye. A player who has joined the
/// section since has the round where they played it ([roundPlayed]).
String crosstableCell(
  Event event,
  Round round,
  String playerId,
  Map<String, int> numbers, {
  Section? section,
}) {
  (section, round) = _playedIn(event, section, round, playerId);
  final seats = roundSeats(round, playerId);
  if (seats.isEmpty) {
    final bye = round.byes.where((b) => b.player == playerId).firstOrNull;
    if (bye == null) return '--';
    return byeMark(bye.points, doubleGames: section?.doubleGames ?? false);
  }
  return seats
      .map((seat) {
        final game = seat.game, points = seat.points;
        final code = !game.outcome.resolved
            ? '?'
            : !game.outcome.played
            ? (points == 2 ? 'X' : 'F')
            : points == 2
            ? 'W'
            : points == 1
            ? 'D'
            : 'L';
        // Rule 18G: an adjudicated result is marked on the chart.
        final opponent =
            numbers[seat.opponent] ??
            ' ${reportName(event.player(seat.opponent).name)} ';
        return '$code$opponent${seat.white ? 'w' : 'b'}${game.adjudicated ? ' ADJ' : ''}';
      })
      .join('/');
}

/// The small marks in a wall chart box: whom the player met, as a pairing
/// number (with F/X for a forfeit, ? while unresolved) or the kind of bye,
/// and the color they had. Double-game legs are joined with a slash.
({String opponent, String color}) wallChartMarks(
  Event event,
  Round round,
  String playerId,
  Map<String, int> numbers, {
  // A fixed schedule's coming round: the pairing, with no result to mark.
  bool scheduled = false,
}) {
  final Section? section;
  (section, round) = _playedIn(event, null, round, playerId);
  final seats = roundSeats(round, playerId);
  if (seats.isEmpty) {
    final bye = round.byes.where((b) => b.player == playerId).firstOrNull;
    if (bye == null) return (opponent: '-', color: '');
    final doubleGames = section?.doubleGames ?? false;
    return (
      opponent: switch (byeMark(bye.points, doubleGames: doubleGames)) {
        'B---' => 'bye',
        'H---' => '½ bye',
        _ => '0 bye',
      },
      color: '',
    );
  }
  String opponent(Seat seat) {
    final game = seat.game, other = seat.opponent;
    final mark = scheduled
        ? ''
        : !game.outcome.resolved
        ? ' ?'
        : !game.outcome.played
        ? (seat.points == 2 ? ' X' : ' F')
        : '';
    return '${numbers[other] ?? reportName(event.player(other).name)}$mark';
  }

  return (
    opponent: seats.map(opponent).join('/'),
    color: seats.map((seat) => seat.white ? 'W' : 'B').join('/'),
  );
}

/// The rounds of a fixed schedule still to come, by number, so a round robin's
/// wall chart shows every pairing from the start. Empty when pairings depend
/// on results.
Map<int, Round> wallChartScheduledRounds(Event event, Section section) {
  final fixed =
      (hasFixedSchedule(section) && !section.sideGames) ||
      (section.format == Format.scheveningen &&
          scheveningenProblem(event, section) == null);
  if (!fixed) return const {};
  return {
    for (final round in reportPairingRounds(section, event: event))
      if (!section.rounds.any((r) => r.number == round.number))
        round.number: round,
  };
}

/// A name on one line: a line break or tab pasted into a name would split a
/// printed row or misalign a text column.
String reportName(String name) => name.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Rule 28O: `NEW` for a player with no rating and no US Chess ID, `UNR`
/// for any other unrated player.
String wallChartRating(Player player) => player.rating != 0
    ? '${player.rating}'
    : player.memberId.trim().isEmpty
    ? 'NEW'
    : 'UNR';

/// The wall chart (rule 28O): the crosstable in pairing-number order, with a
/// column for every planned round so results can be pencilled in between
/// prints, and withdrawn players marked. Posted before round 1 so players can
/// find their number and check their name and rating.
String wallChart(Event e, {bool asciiOnly = false, String? sectionId}) =>
    crosstable(e, asciiOnly: asciiOnly, sectionId: sectionId, wall: true);

/// Every round a wall chart has a column for: the planned rounds, plus any
/// extra round that was actually played.
List<int> wallChartRounds(Section s) {
  final planned = s.format == Format.ladder ? 0 : s.plannedRounds;
  final last = s.rounds.isEmpty ? 0 : s.rounds.last.number;
  final count = planned > last ? planned : last;
  return [
    for (var n = 1; n <= count; n++)
      if (n > last || s.rounds.any((r) => r.number == n)) n,
  ];
}

/// A chart row for each player who has left [s] after playing in it, with
/// the points scored there and no place.
List<Standing> _departedRows(Event e, Section s) => [
  for (final id in departedPlayers(e, s))
    Standing(e.player(id), cumulativeScores(e, s, id).lastOrNull ?? 0, 0, 0, 0),
];

/// The name in a chart row, saying where a departed player went.
String _chartName(Event e, Section s, Standing row, {required bool wall}) {
  final p = row.player, name = reportName(p.name);
  if (!s.players.contains(p.id)) {
    final now = e.sectionOf(p.id);
    return '$name (${now == null ? 'left the section' : 'moved to ${reportName(now.name)}'})';
  }
  return wall && p.withdrawn ? '$name (withdrawn)' : name;
}

String crosstable(
  Event e, {
  bool asciiOnly = false,
  String? sectionId,
  bool wall = false,
}) {
  final lines = <String>['${e.name} | ${e.date} | revision ${e.revision}', ''];
  for (final s in e.sections.where(
    (s) => s.players.isNotEmpty && (sectionId == null || s.id == sectionId),
  )) {
    final numbers = chartNumbers(e, s);
    // A ladder reads top down: # is the place, not a pairing number.
    final rows = standings(e, s);
    if (s.format == Format.ladder || wall) {
      rows.sort(
        (a, b) => numbers[a.player.id]!.compareTo(numbers[b.player.id]!),
      );
    }
    rows.addAll(_departedRows(e, s));
    final columns = wall
        ? wallChartRounds(s)
        : [for (final r in s.rounds) r.number];
    final nameWidth = rows.fold(12, (int n, Standing r) {
      final width = _chartName(e, s, r, wall: wall).length;
      return width > n ? width : n;
    });
    // Rule 28O: each cell is the result, then the score so far.
    final carries = reentryCarries(e, s);
    final cells = [
      for (final row in rows)
        if (cumulativeScores(e, s, row.player.id, carries: carries)
            case final totals)
          [
            for (final n in columns)
              if (s.rounds.indexWhere((r) => r.number == n) case final i)
                i < 0
                    ? ''
                    : '${crosstableCell(e, s.rounds[i], row.player.id, numbers, section: s)} ${scoreText(totals[i])}',
          ],
    ];
    final cellWidth = cells
        .expand((row) => row)
        .fold(s.doubleGames ? 22 : 12, (n, cell) => max(n, cell.length));
    lines.add(
      s.format == Format.ladder
          ? '${s.name} — ladder, ${s.rounds.length} ${s.rounds.length == 1 ? 'batch' : 'batches'} of challenge games'
          : '${s.name} — ${s.rounds.length}/${s.plannedRounds} rounds',
    );
    if (matchScoreLine(e, s) case final match?) lines.add(match);
    lines.add(
      '${'#'.padLeft(3)}  ${'Name'.padRight(nameWidth)}  ${'Rtg'.padLeft(4)}  ${'Pts'.padLeft(4)}  ${[for (final n in columns) 'R$n'.padRight(cellWidth)].join(' ')}',
    );
    for (final (i, row) in rows.indexed) {
      final name = _chartName(e, s, row, wall: wall);
      lines.add(
        '${numbers[row.player.id].toString().padLeft(3)}  ${name.padRight(nameWidth)}  ${wallChartRating(row.player).padLeft(4)}  ${scoreText(row.points).padLeft(4)}  ${[for (final cell in cells[i]) cell.padRight(cellWidth)].join(' ')}',
      );
    }
    // A knockout places by the bracket, not by points.
    if (s.format == Format.knockout) {
      lines.addAll(['', ...knockoutBracketLines(e, s)]);
    }
    if (TeamAwards.tryOf(s) != null) {
      lines.addAll(['', ...teamStandingsLines(e, s)]);
    }
    lines.add('');
  }
  var text = lines.join('\n');
  if (asciiOnly) {
    // The report's own punctuation has ASCII equivalents; names do not.
    for (final MapEntry(:key, :value) in _asciiPunctuation.entries) {
      text = text.replaceAll(key, value);
    }
    if (text.codeUnits.any((c) => c > 127)) {
      throw const TournamentException(
        'ASCII export requires ASCII name aliases. Use UTF-8 text or PDF to preserve these names.',
      );
    }
  }
  return text;
}

/// A Scheveningen is a match between two teams: its score so far, as
/// "Match: Lions 5.5 – Tigers 2.5" in plain figures. Null for any other
/// section, or a Scheveningen whose teams are not set up yet.
String? matchScoreLine(Event e, Section s) {
  if (s.format != Format.scheveningen || scheveningenProblem(e, s) != null) {
    return null;
  }
  final (home, away) = scheveningenScore(e, s);
  return 'Match: ${reportName(s.homeTeam)} ${scoreText(home)} – '
      '${reportName(scheveningenAwayLabel(e, s))} ${scoreText(away)}';
}

/// The non-ASCII punctuation the text reports themselves print (dashes in
/// headings and the knockout bracket, the separator in its summary), with
/// the ASCII each becomes in an ASCII-only export.
const _asciiPunctuation = {'—': '-', '–': '-', '·': '-'};

/// Scholastic team standings as text (Scholastic Regulations 10.2,
/// 12.3.3; rule 31A1): one line per team with its place, score, tie-break
/// totals and the players whose scores count. Empty without team awards.
List<String> teamStandingsLines(Event e, Section s) {
  final awards = TeamAwards.tryOf(s);
  if (awards == null) return const [];
  final rows = teamStandings(e, s, awards: awards);
  final width = rows.fold(
    12,
    (int n, t) => reportName(t.team).length > n ? reportName(t.team).length : n,
  );
  // Plain figures (1.5, not 1½) so an ASCII export stays ASCII.
  String points(TeamScoring method, int n) =>
      method == TeamScoring.topN ? scoreText(n) : '$n';
  String figure(TiebreakValue v) {
    final n = v.number;
    return n == n.roundToDouble() ? '${n.round()}' : '$n';
  }

  return [
    'Teams — ${awards.summary}',
    '${'Rank'.padRight(5)} ${'Team'.padRight(width)}  ${'Score'.padLeft(6)}  '
        '${[for (final m in teamTiebreakMethods) m.short.padLeft(6)].join(' ')}  Counting players',
    for (final t in rows)
      '${(!t.eligible
              ? '—'
              : rows.where((o) => o.rank == t.rank).length > 1
              ? 'T-${t.rank}'
              : '${t.rank}').padRight(5)} '
          '${reportName(t.team).padRight(width)}  ${points(t.method, t.score).padLeft(6)}  '
          '${[for (final v in t.tiebreaks.take(teamTiebreakMethods.length)) figure(v).padLeft(6)].join(' ')}  '
          '${t.counting.map((m) => '${reportName(m.player.name)} ${points(t.method, m.points)}').join(', ')}'
          '${t.eligible ? '' : ' (needs ${awards.minPlayers} players, 10.2.2)'}',
    'Team ties: ${teamTiebreakLabels.join(', ').replaceAll('–', '-')} '
        '(Scholastic Regulations 12.3.3).',
  ];
}

/// Rules 32–33 on screen: the prize table, who takes what, and the
/// pooling arithmetic behind it, per section.
String prizeReport(Event e, {String? sectionId}) {
  final lines = <String>['${e.name} | ${e.date} | revision ${e.revision}', ''];
  for (final s in e.sections.where(
    (s) => s.players.isNotEmpty && (sectionId == null || s.id == sectionId),
  )) {
    final a = allocatePrizes(e, s);
    final payout = PrizePayout.of(e, s);
    final teams = allocateTeamPrizes(e, s);
    lines.add(
      '${s.name} — ${a.entries} entries'
      '${a.table.basedOn > 0 ? ', based on ${a.table.basedOn}' : ''}'
      '${payout.reduced ? ', paying ${payout.paying}' : ''}',
    );
    if (!teams.isEmpty) lines.addAll([..._teamPrizeLines(teams), '']);
    if (a.table.isEmpty) {
      lines
        ..add(teams.isEmpty ? 'No prizes announced.' : 'No individual prizes.')
        ..add('');
      continue;
    }
    final played = prizePlayStarted(s);
    for (final line in a.lines) {
      lines.add(
        '${line.prize.title.padRight(24)} ${_prizeAmount(line).padLeft(16)}  ${played ? _prizeOutcome(e, line) : ''}'
            .trimRight(),
      );
      if (played && line.trophyNote.isNotEmpty) {
        lines.add('${''.padRight(42)}${line.trophyNote}');
      }
    }
    lines.add('');
    if (!played) {
      lines.addAll(['No results yet.', '']);
      continue;
    }
    for (final w in a.awards) {
      lines.add(
        '${reportName(w.name).padRight(28)} ${scoreText(w.points).padLeft(4)}  '
        '${w.cents > 0 ? dollars(w.cents).padLeft(9) : ''.padLeft(9)}'
        '${w.trophies.isEmpty ? '' : '  ${w.trophies.map((t) => t.awardTitle).join(', ')}'}',
      );
    }
    lines.add('Total paid: ${dollars(a.paidCents)}');
    lines.add('');
    for (final x in a.explanations) {
      lines.add('• $x');
    }
    lines.add('');
  }
  return lines.join('\n');
}

/// Team prizes (Scholastic Regulations 10.2): each prize, the team that
/// takes it, then the reasoning.
List<String> _teamPrizeLines(TeamPrizeAllocation a) => [
  'Team prizes',
  for (final l in a.lines)
    '${l.prize.title.padRight(24)} ${_teamPrizeAmount(l).padLeft(16)}  ${_teamPrizeOutcome(l)}',
  for (final x in a.explanations) '• $x',
];

String _teamPrizeAmount(TeamPrizeLine l) => [
  if (l.prize.cents > 0)
    l.paidCents == l.prize.cents
        ? dollars(l.prize.cents)
        : '${dollars(l.paidCents)} of ${dollars(l.prize.cents)}',
  if (l.prize.trophy) 'trophy',
].join(' + ');

String _teamPrizeOutcome(TeamPrizeLine l) => [
  if (l.cash.length == 1 && l.pooledWith.isEmpty)
    reportName(l.cash.keys.single)
  else if (l.cash.isNotEmpty)
    '${l.pooledWith.isEmpty ? 'shared' : 'pooled'}: '
        '${l.cash.entries.map((c) => '${reportName(c.key)} ${dollars(c.value)}').join(', ')}',
  if (l.trophyTeam != null) 'trophy: ${reportName(l.trophyTeam!)}',
  if (l.note.isNotEmpty) l.note,
].join(' · ');

String _prizeAmount(PrizeLine line) => [
  if (line.prize.cents > 0)
    line.paidCents == line.prize.cents
        ? dollars(line.prize.cents)
        : '${dollars(line.paidCents)} of ${dollars(line.prize.cents)}',
  if (line.prize.trophy) line.prize.award.toLowerCase(),
].join(' + ');

String _prizeOutcome(Event e, PrizeLine line) {
  String name(String id) => reportName(
    line.names[id] ??
        e.players.where((p) => p.id == id).firstOrNull?.name ??
        id,
  );
  final cash = line.cash.entries.toList();
  final parts = <String>[
    if (cash.length == 1 && line.pooledWith.isEmpty)
      name(cash.single.key)
    else if (cash.isNotEmpty)
      '${line.pooledWith.isEmpty ? 'shared' : 'pooled'}: '
          '${cash.map((c) => '${name(c.key)} ${dollars(c.value)}').join(', ')}',
    if (line.trophyWinner != null)
      '${line.prize.award.toLowerCase()}: ${name(line.trophyWinner!)}',
    if (line.note.isNotEmpty) line.note,
  ];
  return parts.join(' · ');
}

/// Starts with a byte-order mark: without one, Excel on Windows reads UTF-8
/// as the system code page and garbles names such as José.
///
/// Rule 34B: the tie-break columns are headed by the posted method names.
/// Every selected section shares one header, so the columns are the first
/// section's methods; a section ranked by other methods leaves them blank.
String standingsCsv(Event e, {String? sectionId}) {
  final sections = e.sections
      .where((s) => sectionId == null || s.id == sectionId)
      .toList();
  final methods = sections.isEmpty
      ? const <TiebreakMethod>[]
      : standingsTiebreaks(e, sections.first);
  final numbers = {for (final s in sections) s.id: pairingNumbers(e, s)};
  return Csv(addBom: true).encode([
    [
      'Section',
      'Pairing number',
      'Name',
      'Rating',
      'Points',
      for (final m in methods) '${m.label} (${m.rule})',
    ],
    for (final s in sections)
      for (final row in standings(e, s))
        [
          _safe(s.name),
          numbers[s.id]![row.player.id],
          _safe(reportName(row.player.name)),
          row.player.rating,
          scoreText(row.points),
          for (final m in methods) row.tiebreak(m)?.number ?? '',
        ],
  ]);
}

String _safe(String text) =>
    RegExp(r'^[=+@\-\t\r]').hasMatch(text) ? "'$text" : text;

/// Half-points as printed on paper: ½, 1½.
String _halves(int n) => n == 1
    ? '½'
    : n.isOdd
    ? '${n ~/ 2}½'
    : '${n ~/ 2}';

/// Paper schedules never post rounds or change the tournament. Preserve edited
/// posted pairings; fill the remaining round-robin rounds from the fixed draw.
/// Swiss sheets contain only the selected (or latest posted) round.
List<Round> reportPairingRounds(
  Section section, {
  int? roundNumber,
  bool currentRoundOnly = false,
  Event? event,
}) {
  // A Scheveningen is a fixed table too; with the event's team labels its
  // sheet lists every round like a round robin's.
  final scheveningen =
      event != null &&
      section.format == Format.scheveningen &&
      scheveningenProblem(event, section) == null;
  if (currentRoundOnly ||
      !(hasFixedSchedule(section) || scheveningen) ||
      section.sideGames) {
    if (roundNumber == null) {
      return [if (section.rounds.isNotEmpty) section.rounds.last];
    }
    if (roundNumber == 0) return [];
    final round = section.rounds
        .where((r) => r.number == roundNumber)
        .firstOrNull;
    if (round == null) {
      throw TournamentException('Round $roundNumber is no longer available.');
    }
    return [round];
  }
  final count = min(
    section.plannedRounds,
    scheveningen
        ? scheveningenSchedule(event, section).length
        : sectionSchedule(section).length,
  );
  return [
    for (var n = 1; n <= count; n++)
      section.rounds.where((r) => r.number == n).firstOrNull ??
          (scheveningen
              ? scheveningenPaperRound(event, section, n)
              : paperRound(section, n)),
  ];
}

/// An explicit historical scope never silently substitutes the latest round.
Event eventThroughRound(Event event, int? roundNumber, {String? sectionId}) {
  if (roundNumber == null) return event;
  final scoped = event.sections.where(
    (s) => sectionId == null || s.id == sectionId,
  );
  if (roundNumber < 0 ||
      (roundNumber > 0 &&
          !scoped.any((s) => s.rounds.any((r) => r.number == roundNumber)))) {
    throw TournamentException(
      'Round $roundNumber is no longer available. Close this preview and choose a posted round.',
    );
  }
  return event.copy(
    sections: [
      for (final s in event.sections)
        s.copy(rounds: s.rounds.where((r) => r.number <= roundNumber).toList()),
    ],
  );
}

/// Rank within the requested prize class using the same tie rules as the
/// screen. Class membership is by the rating prizes use, which may be one
/// the director assigned (rule 28F); unrated players are in no class.
List<Standing> reportStandings(
  Event event,
  Section section, {
  int ceiling = 0,
  bool forPrizes = false,
}) {
  final rows = standings(event, section, forPrizes: forPrizes)
      .where(
        (r) =>
            ceiling == 0 ||
            (r.player.effectivePrizeRating > 0 &&
                r.player.effectivePrizeRating < ceiling),
      )
      .toList();
  return rankStandings(rows, tiebreaks: ranksByTiebreaks(event, section));
}

/// "Benjamin Chen (1850)": a name on a pairing sheet with the rating the
/// section goes by.
String _ratedName(Event event, Section section, String id) {
  final p = event.player(id);
  return '${reportName(p.name)} (${chartRating(event, section, p)})';
}

/// What one side of [game] scored, for the Result box of a sheet printed
/// again after play began: 1, ½ or 0, with X and F for a forfeit. Empty
/// until the result is in, for the players to write.
String _boxResult(Game game, {required bool white}) {
  final outcome = game.outcome;
  if (!outcome.resolved) return '';
  final points = white ? outcome.whiteScore : outcome.blackScore;
  if (!outcome.played) return points == 2 ? 'X' : 'F';
  return _halves(points);
}

/// The rating [player] is paired by in [section] as a chart shows it: a
/// FIDE-rated section goes by its FIDE order's ratings, any other by the
/// player's own, with `NEW` or `UNR` for none ([wallChartRating]). The
/// boards on screen and the pairing sheets both use this.
String chartRating(Event event, Section section, Player player) {
  final rating = section.fideRated
      ? fideRankingRating(event, section, player)
      : player.rating;
  return wallChartRating(player.copy(rating: rating));
}

/// Fixed player numbers stay readable even after the standings order changes.
/// Only the round cells are bisected; the player's name spans both halves.
List<pw.Widget> _roundRobinPairingGrid(
  Event event,
  Section section,
  List<Round> rounds,
) {
  final numbers = pairingNumbers(event, section);
  // Seven single games fit across, so an eight-player round robin is one
  // table; a double game splits its box and needs the wider columns.
  final perTable = section.doubleGames ? 5 : 7;
  const line = pw.BorderSide(width: 0.6);
  pw.Widget label(String text, {bool header = false, bool left = false}) =>
      pw.Container(
        height: header ? 28 : 60,
        alignment: left ? pw.Alignment.centerLeft : pw.Alignment.center,
        padding: const pw.EdgeInsets.symmetric(horizontal: 7),
        child: pw.Text(
          text,
          style: pw.TextStyle(
            fontSize: header ? 11 : 12,
            fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      );
  // A posted opponent who has since left the roster has no number.
  String opponentLabel(String id) =>
      numbers[id]?.toString() ??
      ' ${reportName(event.players.where((p) => p.id == id).firstOrNull?.name ?? '?')}';
  pw.Widget roundCell(String player, Round round) {
    final seats = roundSeats(round, player);
    final bye = round.byes.where((b) => b.player == player).firstOrNull;
    final labels = seats.isEmpty
        ? [(bye == null ? '-' : 'Bye', '', '')]
        : [
            for (final seat in seats)
              (
                (seat.white ? 'W' : 'B') + opponentLabel(seat.opponent),
                'board ${seat.game.board}',
                _boxResult(seat.game, white: seat.white),
              ),
          ];
    return pw.Row(
      children: [
        for (final (index, (text, board, result)) in labels.indexed)
          pw.Expanded(
            child: pw.Container(
              decoration: pw.BoxDecoration(
                border: pw.Border(left: index == 0 ? pw.BorderSide.none : line),
              ),
              child: pw.Column(
                children: [
                  pw.Container(
                    height: 27,
                    alignment: pw.Alignment.center,
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(bottom: line),
                    ),
                    child: pw.Column(
                      mainAxisSize: pw.MainAxisSize.min,
                      children: [
                        pw.Text(text, style: const pw.TextStyle(fontSize: 12)),
                        if (board.isNotEmpty)
                          pw.Text(
                            board,
                            style: const pw.TextStyle(fontSize: 7.5),
                          ),
                      ],
                    ),
                  ),
                  pw.Container(
                    height: 33,
                    alignment: pw.Alignment.center,
                    child: result.isEmpty
                        ? null
                        : pw.Text(
                            result,
                            style: const pw.TextStyle(fontSize: 14),
                          ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  return [
    pw.Padding(
      padding: const pw.EdgeInsets.only(top: 14, bottom: 8),
      child: pw.Text(
        'Round-robin pairing sheet',
        style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
      ),
    ),
    // Keep larger round robins legible instead of squeezing every round across.
    for (var offset = 0; offset < rounds.length; offset += perTable) ...[
      pw.Table(
        border: pw.TableBorder.all(width: 0.6),
        columnWidths: {
          0: const pw.FixedColumnWidth(28),
          1: const pw.FlexColumnWidth(2.5),
          for (var i = 0; i < rounds.skip(offset).take(perTable).length; i++)
            i + 2: const pw.FlexColumnWidth(),
        },
        children: [
          pw.TableRow(
            repeat: true,
            decoration: const pw.BoxDecoration(color: PdfColors.grey100),
            children: [
              label('#', header: true),
              label('Player', header: true, left: true),
              for (final round in rounds.skip(offset).take(perTable))
                label(
                  rounds.length > 5
                      ? 'R${round.number}'
                      : 'Round ${round.number}',
                  header: true,
                ),
            ],
          ),
          for (final player in section.players)
            pw.TableRow(
              children: [
                label('${numbers[player]}'),
                label(_ratedName(event, section, player), left: true),
                for (final round in rounds.skip(offset).take(perTable))
                  roundCell(player, round),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 8),
    ],
    pw.Text(
      'W = White, B = Black; number = opponent, with the board to play on '
      'under it. Write your result below.'
      '${section.doubleGames ? ' Paired boxes are games 1 and 2, left to right.' : ''}',
      style: const pw.TextStyle(fontSize: 10),
    ),
  ];
}

/// A table column as wide as its text, but no wider than [most], so one long
/// cell cannot take the room the wrapping columns need.
class _UpTo extends pw.TableColumnWidth {
  const _UpTo(this.most);
  final double most;

  @override
  pw.ColumnLayout layout(
    pw.Widget child,
    pw.Context context,
    pw.BoxConstraints constraints,
  ) => pw.ColumnLayout(
    min(
      const pw.IntrinsicColumnWidth().layout(child, context, constraints).width,
      most,
    ),
    0,
  );
}

Future<Uint8List> reportPdf(
  Event e,
  ReportKind kind, {
  String? sectionId,
  bool a4 = false,
  int? roundNumber,
  Map<String, int>? roundNumbers,
  bool currentRoundOnly = false,
  int ceiling = 0,
  bool forPrizes = false,
  bool alphabetical = false,
  pw.Font? font,
  pw.Font? bold,
}) async {
  final source = e;
  if (roundNumbers != null &&
      roundNumbers.keys.any((id) => !source.sections.any((s) => s.id == id))) {
    throw const TournamentException(
      'A selected section is no longer available. Close this preview and select sections again.',
    );
  }
  if (roundNumbers == null && roundNumber != null) {
    eventThroughRound(source, roundNumber, sectionId: sectionId);
  }
  if (kind == ReportKind.conditions) {
    return conditionsPdf(source, a4: a4, font: font, bold: bold);
  }
  // Of several sections, the awards sheet has a page for those with prizes.
  final prized =
      kind == ReportKind.prizes &&
      source.sections.any(
        (s) =>
            s.players.isNotEmpty &&
            s.prizes.list.isNotEmpty &&
            (sectionId == null || s.id == sectionId) &&
            (roundNumbers == null || roundNumbers.containsKey(s.id)),
      );
  final scopes = [
    for (final s in source.sections)
      if (s.players.isNotEmpty &&
          (!prized || s.prizes.list.isNotEmpty) &&
          (sectionId == null || s.id == sectionId) &&
          (roundNumbers == null || roundNumbers.containsKey(s.id)) &&
          (roundNumbers != null ||
              roundNumber == null ||
              roundNumber == 0 ||
              hasFixedQuadSchedule(s) ||
              s.rounds.any((r) => r.number == roundNumber)))
        s,
  ];
  if (kind == ReportKind.slips) {
    final boards = resultSlipBoards(
      source,
      sections: scopes,
      rounds: {
        for (final s in scopes) s.id: roundNumbers?[s.id] ?? roundNumber,
      },
    );
    if (boards.isEmpty) {
      throw TournamentException(
        scopes.any((s) => s.rounds.isNotEmpty)
            ? 'Every board already has its result, so no slips are needed.'
            : 'Pairings have not been created yet.',
      );
    }
    return resultSlipsPdf(source, boards, a4: a4, font: font, bold: bold);
  }
  final doc = pw.Document();
  // Several sections in one hall get one list by name, for a player who does
  // not know which sheet to read.
  final hall = scopes.length > 1;
  final byName = <(Section, Round)>[];
  final theme = font == null
      ? null
      : pw.ThemeData.withFont(base: font, bold: bold ?? font);
  for (final scope in scopes) {
    final requested = roundNumbers?[scope.id] ?? roundNumber;
    // A quad's later rounds may be unposted yet still shown and printed.
    // Rounds post in order, so "through round n" is then all of its rounds.
    // An explicit per-section round stays strict.
    final number =
        roundNumbers == null &&
            hasFixedQuadSchedule(scope) &&
            requested != null &&
            requested > scope.rounds.length
        ? null
        : requested;
    e = eventThroughRound(source, number, sectionId: scope.id);
    final s = e.sections.firstWhere((s) => s.id == scope.id);
    // Rule 30B prize standings belong to round robins and quads, as on
    // screen: a Swiss section printed beside one keeps its own standings.
    final prizes = forPrizes && hasFixedSchedule(s);
    final table = reportStandings(e, s, ceiling: ceiling, forPrizes: prizes);
    final widgets = <pw.Widget>[];
    void title(String text) => widgets.add(
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 12),
        child: pw.Text(
          text,
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
      ),
    );
    // A Scheveningen's match score under the sheet title.
    void matchScore() {
      if (matchScoreLine(e, s) case final line?) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Text(line, style: const pw.TextStyle(fontSize: 12)),
          ),
        );
      }
    }

    // [flex] names the columns that wrap, sharing the width the others
    // leave: figures and amounts keep a line of their own, up to [cap].
    void grid(
      List<String> headers,
      List<List<String>> rows, {
      Map<int, double> flex = const {},
      double cap = 110,
      double fontSize = 12,
      double padding = 6,
      double? rowPadding,
    }) => widgets.add(
      pw.TableHelper.fromTextArray(
        headers: headers,
        data: rows,
        columnWidths: flex.isEmpty
            ? null
            : {
                for (var i = 0; i < headers.length; i++)
                  i: flex[i] == null
                      ? _UpTo(cap)
                      : pw.FlexColumnWidth(flex[i]!),
              },
        // Read from a step away on the wall.
        cellStyle: pw.TextStyle(fontSize: fontSize),
        headerStyle: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: pw.FontWeight.bold,
        ),
        cellPadding: pw.EdgeInsets.symmetric(
          horizontal: padding,
          vertical: rowPadding ?? padding,
        ),
      ),
    );
    if (kind == ReportKind.sections) {
      // The section's players by pairing number. Pairings print from the
      // Pairings view, so this sheet never depends on a round existing.
      title('Players');
      widgets.add(
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Player', 'Rating', 'US Chess ID'],
          data: [
            for (final MapEntry(key: id, value: number) in pairingNumbers(
              source,
              scope,
            ).entries)
              [
                '$number',
                '${reportName(source.player(id).name)}'
                    '${source.player(id).withdrawn ? ' (withdrawn)' : ''}',
                source.player(id).rating == 0
                    ? 'UNR'
                    : '${source.player(id).rating}',
                source.player(id).memberId,
              ],
          ],
          columnWidths: {
            0: const pw.FixedColumnWidth(32),
            1: const pw.FlexColumnWidth(),
            2: const pw.FixedColumnWidth(64),
            3: const pw.FixedColumnWidth(96),
          },
          cellAlignments: {
            0: pw.Alignment.centerRight,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerLeft,
          },
          headerAlignments: {
            0: pw.Alignment.centerRight,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerLeft,
          },
          cellStyle: const pw.TextStyle(fontSize: 12),
          headerStyle: pw.TextStyle(
            fontSize: 12,
            fontWeight: pw.FontWeight.bold,
          ),
          cellPadding: const pw.EdgeInsets.all(6),
        ),
      );
    }
    if (kind == ReportKind.pairings || kind == ReportKind.packet) {
      // A quad prints its complete reusable grid from every print entry. Larger
      // round robins print the same grid to post, then the board tables players
      // need to find their seats; Swiss has only the selected round's table.
      final quadGrid = hasFixedQuadSchedule(scope);
      final rounds = reportPairingRounds(
        scope,
        roundNumber: number,
        currentRoundOnly: currentRoundOnly && !quadGrid,
        event: source,
      );
      // A posted schedule shows every round; the list by name wants the one
      // being played.
      final current =
          rounds.where((r) => r.number == roundNumber).firstOrNull ??
          rounds.where((r) => !r.complete).firstOrNull ??
          rounds.lastOrNull;
      if (current != null) byName.add((scope, current));
      if (rounds.isEmpty) {
        title('Pairings');
        widgets.add(pw.Text('Pairings have not been created yet.'));
      }
      if (quadGrid && rounds.isNotEmpty) {
        widgets.addAll(_roundRobinPairingGrid(source, scope, rounds));
      } else if (hasFixedSchedule(scope) &&
          !scope.sideGames &&
          !currentRoundOnly &&
          rounds.length > 1) {
        widgets.addAll(_roundRobinPairingGrid(source, scope, rounds));
        widgets.add(pw.NewPage());
      }
      for (final round in quadGrid ? <Round>[] : rounds) {
        widgets.add(pw.NewPage(freeSpace: 100));
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 5),
            child: pw.Text(
              'Round ${round.number}',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
          ),
        );
        // Rule 17B1: a changed start time or other notice travels with the
        // pairings.
        if (round.note.trim().isNotEmpty) {
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 5),
              child: pw.Text(
                round.note.trim(),
                style: const pw.TextStyle(fontSize: 10),
              ),
            ),
          );
        }
        widgets.add(
          pw.TableHelper.fromTextArray(
            headers: ['Board', 'Result', 'White', 'Black', 'Result'],
            data: [
              for (final g in round.games)
                [
                  '${g.board}${scope.doubleGames ? ' / ${g.leg}' : ''}',
                  _boxResult(g, white: true),
                  // A bughouse side is both partners.
                  [
                    g.white,
                    if (g.whitePartner.isNotEmpty) g.whitePartner,
                  ].map((id) => _ratedName(source, scope, id)).join(' / '),
                  [
                    g.black,
                    if (g.blackPartner.isNotEmpty) g.blackPartner,
                  ].map((id) => _ratedName(source, scope, id)).join(' / '),
                  _boxResult(g, white: false),
                ],
            ],
            tableWidth: pw.TableWidth.max,
            columnWidths: {
              0: const pw.FixedColumnWidth(38),
              1: const pw.FixedColumnWidth(42),
              2: const pw.FlexColumnWidth(),
              3: const pw.FlexColumnWidth(),
              4: const pw.FixedColumnWidth(42),
            },
            cellAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.center,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.centerLeft,
              4: pw.Alignment.center,
            },
            headerAlignments: {
              0: pw.Alignment.center,
              1: pw.Alignment.center,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.centerLeft,
              4: pw.Alignment.center,
            },
            border: pw.TableBorder.all(color: PdfColors.black, width: 0.6),
            cellStyle: const pw.TextStyle(fontSize: 11),
            headerStyle: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 7,
            ),
            headerPadding: const pw.EdgeInsets.all(5),
            cellHeight: 30,
          ),
        );
        for (final bye in round.byes) {
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 5),
              child: pw.Text(
                '${reportName(source.player(bye.player).name)}: ${bye.allocated ? 'Bye' : bye.reason} (${_halves(bye.points)})',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ),
          );
        }
        if (alphabetical && !hall) {
          widgets.addAll(_alphabeticalPairings(source, [(scope, round)]));
        }
      }
    }
    if (kind == ReportKind.standings && s.format == Format.ladder) {
      title('Ladder');
      String name(String id) => reportName(e.player(id).name);
      grid(
        ['#', 'Player', 'Rating', 'Games', 'Last result'],
        [
          for (final (i, id) in s.players.indexed)
            [
              '${i + 1}',
              name(id),
              wallChartRating(e.player(id)),
              '${ladderGames(s, id).length}',
              ladderLastResult(s, id, name),
            ],
        ],
      );
      widgets.add(
        pw.Text(
          'Challenge up to $ladderChallengeRange places above you. A win takes the loser\'s place; '
          'a draw or a loss changes nothing.',
          style: const pw.TextStyle(fontSize: 9),
        ),
      );
    } else if (kind == ReportKind.standings) {
      title(
        'Standings${ceiling == 0 ? '' : ' · Under $ceiling'}${prizes ? ' · Excluding early round-robin withdrawals' : ''}',
      );
      matchScore();
      // Rule 34B: the posted order, named in full under the grid.
      final methods = standingsTiebreaks(e, s);
      grid(
        [
          'Rank',
          'Player',
          'Rating',
          'Points',
          for (final m in methods) m.short,
        ],
        [
          for (final r in table)
            [
              r.place,
              reportName(r.player.name),
              r.player.rating == 0 ? 'UNR' : '${r.player.rating}',
              _halves(r.points),
              for (final m in methods) r.tiebreak(m)?.text ?? '',
            ],
        ],
        flex: const {1: 1},
      );
      widgets.add(
        pw.Text(
          'Tie-breaks (rule 34B): ${[for (final (i, m) in methods.indexed) '${i + 1}. ${m.label} (${m.rule})'].join(', ')}. '
          '${ranksByTiebreaks(e, s) ? 'Equal values on every method remain tied.' : 'Places are shared on points; the values are shown for reference.'}',
          style: const pw.TextStyle(fontSize: 9),
        ),
      );
      // Scholastic team awards: the team standings under the individuals.
      if (TeamAwards.tryOf(s) case final awards?) {
        final teams = teamStandings(e, s, awards: awards);
        title('Teams · ${awards.summary}');
        grid(
          [
            'Rank',
            'Team',
            'Counting players',
            awards.method == TeamScoring.topN ? 'Score' : 'Rollins',
            for (final m in teamTiebreakMethods) m.short,
          ],
          [
            for (final t in teams)
              [
                !t.eligible
                    ? '—'
                    : teams.where((o) => o.rank == t.rank).length > 1
                    ? 'T-${t.rank}'
                    : '${t.rank}',
                reportName(t.team),
                t.counting
                    .map(
                      (m) =>
                          '${reportName(m.player.name)} ${formatTeamPoints(t.method, m.points)}',
                    )
                    .join(', '),
                t.scoreText,
                for (final v in t.tiebreaks.take(teamTiebreakMethods.length))
                  v.text,
              ],
          ],
          flex: const {1: 2, 2: 4},
        );
        widgets.add(
          pw.Text(
            'Team score: ${awards.description}. '
            '— = fewer than ${awards.minPlayers} players, not eligible for a team prize.',
            style: const pw.TextStyle(fontSize: 9),
          ),
        );
      }
      // A knockout places by the bracket, not by points.
      if (s.format == Format.knockout) {
        widgets.add(pw.SizedBox(height: 8));
        widgets.add(
          pw.Text(
            knockoutBracketLines(e, s).join('\n'),
            style: const pw.TextStyle(fontSize: 9),
          ),
        );
      }
    }
    if (kind == ReportKind.wallChart) {
      // The chart posted on the wall (rule 28O): one row per pairing number,
      // one box per planned round. Each box carries the opponent's number in
      // its top corner, the color in its bottom corner and the score so far
      // large in the middle, as a TD would pencil it in; the last box is the
      // total and Pos is filled once the section is complete.
      title('Wall chart');
      final numbers = chartNumbers(e, s);
      final rows = [
        ...table,
        if (ceiling == 0) ..._departedRows(e, s),
      ]..sort((a, b) => numbers[a.player.id]!.compareTo(numbers[b.player.id]!));
      final columns = wallChartRounds(s);
      final scheduled = wallChartScheduledRounds(e, s);
      final carries = reentryCarries(e, s);
      final complete =
          columns.isNotEmpty &&
          columns.every(
            (n) => s.rounds.any(
              (r) => r.number == n && r.games.every((g) => g.outcome.resolved),
            ),
          );
      pw.Widget small(String text) =>
          pw.Text(text, style: const pw.TextStyle(fontSize: 7));
      pw.Widget head(String text) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: pw.Text(
          text,
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
      );
      pw.Widget box(Standing row, int n) {
        final i = s.rounds.indexWhere((r) => r.number == n);
        if (i < 0) {
          final coming = scheduled[n];
          if (coming == null) return pw.SizedBox(height: 34);
          final marks = wallChartMarks(
            e,
            coming,
            row.player.id,
            numbers,
            scheduled: true,
          );
          return pw.SizedBox(
            height: 34,
            child: pw.Stack(
              children: [
                pw.Positioned(left: 2, top: 1, child: small(marks.opponent)),
                pw.Positioned(left: 2, bottom: 1, child: small(marks.color)),
              ],
            ),
          );
        }
        final marks = wallChartMarks(e, s.rounds[i], row.player.id, numbers);
        return pw.SizedBox(
          height: 34,
          child: pw.Stack(
            children: [
              pw.Positioned(left: 2, top: 1, child: small(marks.opponent)),
              pw.Positioned(left: 2, bottom: 1, child: small(marks.color)),
              pw.Center(
                child: pw.Text(
                  _halves(
                    cumulativeScores(e, s, row.player.id, carries: carries)[i],
                  ),
                  style: const pw.TextStyle(fontSize: 14),
                ),
              ),
            ],
          ),
        );
      }

      widgets.add(
        pw.Table(
          border: pw.TableBorder.all(width: 0.6),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: {
            0: const pw.FixedColumnWidth(28),
            1: const pw.FlexColumnWidth(3),
            for (var c = 0; c < columns.length; c++)
              2 + c: const pw.FlexColumnWidth(1),
            2 + columns.length: const pw.FixedColumnWidth(32),
          },
          children: [
            pw.TableRow(
              repeat: true,
              children: [
                head('No.'),
                head('Player'),
                for (final n in columns) head('R$n'),
                head('Pos'),
              ],
            ),
            for (final row in rows)
              pw.TableRow(
                decoration: row.player.withdrawn
                    ? const pw.BoxDecoration(
                        color: PdfColor.fromInt(0xffe0e0e0),
                      )
                    : null,
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(
                      '${numbers[row.player.id]}',
                      style: const pw.TextStyle(fontSize: 11),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          _chartName(e, s, row, wall: false),
                          style: const pw.TextStyle(fontSize: 11),
                        ),
                        small(
                          '${wallChartRating(row.player)}'
                          '${row.player.withdrawn ? ' · withdrawn' : ''}',
                        ),
                      ],
                    ),
                  ),
                  for (final n in columns) box(row, n),
                  pw.Center(
                    child: pw.Text(
                      complete && row.rank > 0 ? row.place : '',
                      style: const pw.TextStyle(fontSize: 10.5),
                    ),
                  ),
                ],
              ),
          ],
        ),
      );
      widgets.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text(
            'Players in pairing-number order. In each round box: top, the '
            'opponent\'s number (F = forfeit loss, X = forfeit win, '
            '? = unresolved, bye = full point, ½ bye, 0 bye, - = not paired); '
            'bottom, the color; middle, the score after that round. '
            '${scheduled.isEmpty ? 'A blank box is a round not yet paired.' : 'A box with no score is a round still to play.'} '
            'Pos is the final place. '
            'NEW = unrated with no US Chess ID; UNR = unrated.',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
      );
    }
    if (kind == ReportKind.crosstable) {
      title('Crosstable');
      matchScore();
      final numbers = chartNumbers(e, s);
      final rows = [...table, if (ceiling == 0) ..._departedRows(e, s)];
      final games = s.rounds.length * (s.doubleGames ? 2 : 1);
      // Rule 28O: result on the first line, score so far on the second.
      final carries = reentryCarries(e, s);
      final totals = {
        for (final row in rows)
          row.player.id: cumulativeScores(
            e,
            s,
            row.player.id,
            carries: carries,
          ),
      };
      grid(
        ['#', 'Player', 'Rtg', 'Pts', for (final r in s.rounds) 'R${r.number}'],
        [
          for (final row in rows)
            [
              '${numbers[row.player.id]}',
              _chartName(e, s, row, wall: false),
              wallChartRating(row.player),
              _halves(row.points),
              for (final (i, r) in s.rounds.indexed)
                '${crosstableCell(e, r, row.player.id, numbers, section: s)}\n'
                    '${_halves(totals[row.player.id]![i])}',
            ],
        ],
        // Smaller print for many rounds, so no figure is broken across lines.
        flex: games > 20 ? const {} : const {1: 1},
        cap: s.doubleGames ? 96 : 48,
        fontSize: games > 14
            ? 7
            : games > 10
            ? 8
            : games > 6
            ? 10
            : 12,
        padding: games > 14
            ? 1
            : games > 10
            ? 2
            : games > 6
            ? 4
            : 6,
        // The cells are two lines tall already: closer rows put a section of
        // sixteen on one page.
        rowPadding: games > 14 ? 1 : 2,
      );
      widgets.add(
        pw.Text(
          'W/D/L = win/draw/loss; number = opponent; w/b = color; the second '
          'line is the score after that round. '
          'X/F = forfeit win/loss; ? = unresolved. B--- = full-point bye; '
          'H--- = half-point bye; U--- = zero-point bye (unpaired); '
          '-- = not paired. NEW = unrated with no US Chess ID; UNR = unrated.',
          style: const pw.TextStyle(fontSize: 9),
        ),
      );
    }
    if (kind == ReportKind.prizes) {
      final a = allocatePrizes(e, s);
      final payout = PrizePayout.of(e, s);
      final teamPrizes = allocateTeamPrizes(e, s);
      // Before the first result the whole field is level on nothing.
      final played = prizePlayStarted(s);
      title(
        'Prizes · ${a.entries} entries'
        '${a.table.basedOn > 0 ? ' · based on ${a.table.basedOn}' : ''}'
        '${payout.reduced ? ' · paying ${payout.paying}' : ''}',
      );
      if (!teamPrizes.isEmpty) {
        grid(
          ['Team prize', 'Amount', 'Awarded to'],
          [
            for (final l in teamPrizes.lines)
              [
                l.prize.title,
                _teamPrizeAmount(l),
                played ? _teamPrizeOutcome(l) : '',
              ],
          ],
          flex: const {0: 2, 2: 5},
        );
        for (final x in played ? teamPrizes.explanations : const <String>[]) {
          widgets.add(
            pw.Bullet(text: x, style: const pw.TextStyle(fontSize: 10)),
          );
        }
        widgets.add(pw.SizedBox(height: 12));
      }
      if (a.table.isEmpty) {
        widgets.add(
          pw.Text(
            teamPrizes.isEmpty
                ? 'No prizes are announced for this section.'
                : 'No individual prizes are announced for this section.',
          ),
        );
      } else {
        grid(
          ['Prize', 'Amount', 'Awarded to'],
          [
            for (final line in a.lines)
              [
                line.prize.title,
                _prizeAmount(line),
                [
                  if (played) _prizeOutcome(e, line),
                  if (played && line.trophyNote.isNotEmpty) line.trophyNote,
                ].join('\n'),
              ],
          ],
          flex: const {0: 2, 2: 5},
        );
      }
      if (!a.table.isEmpty && !played) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12),
            child: pw.Text(
              'No results yet; winners print here once play starts.',
            ),
          ),
        );
      } else if (!a.table.isEmpty) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 6),
            child: pw.Text(
              'Awards',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
          ),
        );
        grid(
          ['Player', 'Points', 'Cash', 'Award'],
          [
            for (final w in a.awards)
              [
                reportName(w.name),
                _halves(w.points),
                w.cents > 0 ? dollars(w.cents) : '',
                w.trophies.map((t) => t.awardTitle).join(', '),
              ],
            ['Total', '', dollars(a.paidCents), ''],
          ],
          flex: const {0: 3, 3: 2},
        );
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 6),
            child: pw.Text(
              'How the prizes were allocated',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
          ),
        );
        for (final x in a.explanations) {
          widgets.add(
            pw.Bullet(text: x, style: const pw.TextStyle(fontSize: 10)),
          );
        }
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'Tied cash prizes are pooled and split equally (32B, 34C); '
              'trophies and other awards follow the standings order, ties '
              'broken by tie-breaks (32F1, 33D2, 34A).',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        );
      }
    }
    doc.addPage(
      pw.MultiPage(
        pageFormat: a4 ? PdfPageFormat.a4 : PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(32),
        theme: font == null
            ? null
            : pw.ThemeData.withFont(base: font, bold: bold ?? font),
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              e.name,
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              '${s.name} · ${e.date}${e.practice ? ' · PRACTICE COPY' : ''}',
            ),
          ],
        ),
        footer: (context) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Revision ${e.revision} · ${s.effectiveTimeControl(e)}',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
        build: (_) => widgets,
      ),
    );
  }
  if (scopes.isEmpty) {
    throw const TournamentException(
      'There are no players in the selected sections to print.',
    );
  }
  if (alphabetical && hall && byName.isNotEmpty) {
    doc.addPage(
      pw.MultiPage(
        pageFormat: a4 ? PdfPageFormat.a4 : PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(32),
        theme: theme,
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              source.name,
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'All sections · ${source.date}${source.practice ? ' · PRACTICE COPY' : ''}',
            ),
          ],
        ),
        footer: (context) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Revision ${source.revision}',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.Text(
              '${context.pageNumber} / ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
        build: (_) => _alphabeticalPairings(source, byName),
      ),
    );
  }
  return doc.save();
}

/// Rule 34B: the announced tie-break order, or the US Chess default for
/// the section's format (34E for Swiss, 34F for round robins).
/// A FIDE-rated section announces its C.07 order instead.
String _conditionsTiebreaks(Event e, Section s) => s.fideRated
    ? 'FIDE (C.07): ${fideSectionTiebreaks(e, s).map((m) => '${m.label} (${m.code})').join(', ')}'
    : e.tiebreaks.isNotEmpty
    ? e.tiebreaks.map(tiebreakLabel).join(', ')
    : 'US Chess default: ${defaultTiebreaks(s.format).map((m) => m.label).join(', ')}';

String _conditionsDollars(Object? cents) {
  final n = cents is num ? cents.toInt() : 0;
  final whole = n ~/ 100, part = n % 100;
  final digits = whole.toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return '\$$grouped${part == 0 ? '' : '.${part.toString().padLeft(2, '0')}'}';
}

/// Rules 26A, 34B, 25, 22C4 and 17B1: the announced conditions of the event,
/// to post before round 1. One page per event, not per section.
Future<Uint8List> conditionsPdf(
  Event e, {
  bool a4 = false,
  pw.Font? font,
  pw.Font? bold,
}) async {
  final doc = pw.Document();
  final widgets = <pw.Widget>[];
  final small = const pw.TextStyle(fontSize: 10);
  void heading(String text) => widgets.add(
    pw.Padding(
      padding: const pw.EdgeInsets.only(top: 12, bottom: 4),
      child: pw.Text(
        text,
        style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
      ),
    ),
  );
  void line(String text) => widgets.add(pw.Text(text, style: small));
  void table(List<String> headers, List<List<String>> rows) => widgets.add(
    pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      cellStyle: small,
      headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      cellPadding: const pw.EdgeInsets.all(4),
    ),
  );
  final tds = [
    if (e.tdId.isNotEmpty) 'Chief TD ${e.tdId}',
    if (e.assistantTdId.isNotEmpty) 'Assistant chief TD ${e.assistantTdId}',
    if (e.otherTdIds.isNotEmpty) 'Other TDs ${e.otherTdIds}',
  ];
  line(
    [
      e.endDate.isEmpty ? e.date : '${e.date} – ${e.endDate}',
      if (e.venue.isNotEmpty) e.venue,
      if (e.online) 'Online event (Chapter 10)',
    ].join(' · '),
  );
  if (tds.isNotEmpty) line(tds.join(' · '));
  if (e.policy.trim().isNotEmpty) {
    heading('Announced conditions');
    line(e.policy.trim());
  }

  heading('Sections and pairing rules (rule 26A)');
  table(
    ['Section', 'Format', 'Rounds', 'Time control', 'Pairing settings'],
    [
      for (final s in e.sections)
        [
          s.name,
          s.format.label,
          '${s.plannedRounds}',
          [
            s.effectiveTimeControl(e),
            ?delayHint(s.effectiveTimeControl(e)),
          ].join(' · '),
          [
            if (s.accelerated != Acceleration.none)
              'Accelerated pairings: ${switch (s.accelerated) {
                Acceleration.addedScore => 'added score (28R1)',
                Acceleration.adjustedRating => 'adjusted rating (28R2)',
                Acceleration.sixths => 'sixths (28R3)',
                Acceleration.none || Acceleration.baku => s.accelerated.code,
              }}',
            if (s.avoidTeammates) 'Team-mates not paired (28N)',
            if (s.variations.isNotEmpty)
              'Variations: ${Variation.codes(s.variations).join(', ')}',
            if (hasFixedSchedule(s) && s.rrTable.isNotEmpty)
              'Table: ${s.rrTable}',
            if (s.doubleCycle) 'Double round robin, second cycle (30F)',
            if (s.doubleGames) 'Both colors each round',
            if (ratingRangeText(s) case final range when range.isNotEmpty)
              'Rated $range',
          ].join('; '),
        ],
    ],
  );

  heading('Tie-breaks (rule 34B)');
  for (final s in e.sections) {
    line('${s.name}: ${_conditionsTiebreaks(e, s)}');
  }
  if (e.sections.isEmpty) {
    line(_conditionsTiebreaks(e, Section(id: '', name: '', players: const [])));
  }

  // Scholastic team awards: the announced team scoring (10.2.1, 31A1).
  final teamSections = [
    for (final s in e.sections)
      if (TeamAwards.tryOf(s) case final awards?) (s, awards),
  ];
  if (teamSections.isNotEmpty) {
    heading('Team awards (Scholastic Regulations 10.2)');
    for (final (s, awards) in teamSections) {
      line('${s.name}: ${awards.description}.');
    }
  }

  heading('Half-point byes (rule 22C)');
  for (final s in e.sections) {
    line('${s.name}: ${s.byeRules.describe()}');
  }
  final irrevocable = [
    for (final p in e.players)
      if (p.irrevocableByes.isNotEmpty)
        (p, (p.irrevocableByes.toList()..sort())),
  ];
  heading('Irrevocable byes (rule 22C4)');
  if (irrevocable.isEmpty) {
    line('None declared.');
  } else {
    table(
      ['Player', 'Section', 'Rounds'],
      [
        for (final (p, rounds) in irrevocable)
          [
            reportName(p.name),
            e.sectionOf(p.id)?.name ?? '',
            rounds
                .map(
                  (r) => p.byes[r] == null
                      ? '$r (cancelled: a win counts as a draw for prizes, 22C5)'
                      : '$r',
                )
                .join(', '),
          ],
      ],
    );
  }

  heading('Prizes (rule 25)');
  var anyPrizes = false;
  for (final s in e.sections) {
    final prizes = s.prizes, list = prizes.list;
    if (list.isEmpty) continue;
    anyPrizes = true;
    line(
      [
        s.name,
        if (prizes.fundCents > 0)
          'fund ${_conditionsDollars(prizes.fundCents)}',
        if (prizes.basedOn > 0) 'based on ${prizes.basedOn} entries',
        if (prizes.withdrawnEligible) 'withdrawn players stay eligible',
      ].join(' · '),
    );
    table(
      ['Prize', 'Eligibility', 'Amount'],
      [
        for (final p in list)
          [
            p.title,
            switch (p.kind) {
              // A class may be open at either end.
              PrizeKind.classRange =>
                p.min > 0 && p.max > 0
                    ? '${p.min}–${p.max}'
                    : p.min > 0
                    ? '${p.min} and up'
                    : 'Up to ${p.max}',
              PrizeKind.under => 'Under ${p.max}',
              // 33E: a score prize goes to each player with at least this
              // score.
              PrizeKind.points => '${scoreText(p.points)} points or more',
              PrizeKind.team => 'Team place ${p.place}',
              final kind => kind.label,
            },
            [
              if (p.cents > 0) _conditionsDollars(p.cents),
              if (p.trophy) 'trophy',
            ].join(' + '),
          ],
      ],
    );
  }
  if (!anyPrizes) line('No prize table announced.');

  doc.addPage(
    pw.MultiPage(
      pageFormat: a4 ? PdfPageFormat.a4 : PdfPageFormat.letter,
      margin: const pw.EdgeInsets.all(32),
      theme: font == null
          ? null
          : pw.ThemeData.withFont(base: font, bold: bold ?? font),
      header: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            e.name,
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text('Event conditions${e.practice ? ' · PRACTICE COPY' : ''}'),
        ],
      ),
      footer: (context) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Revision ${e.revision}',
            style: const pw.TextStyle(fontSize: 9),
          ),
          pw.Text(
            '${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ),
      build: (_) => widgets,
    ),
  );
  return doc.save();
}

/// Rule 28J TD TIP: the round's pairings by player name, so a player who
/// cannot find a board number can find their own name. A bughouse partner is
/// listed at the second board of the match, with the other color and the
/// other partner as opponent. Several [rounds], one from each section of the
/// hall, make one list that names each player's section.
List<pw.Widget> _alphabeticalPairings(
  Event source,
  List<(Section, Round)> rounds,
) {
  final hall = rounds.length > 1;
  final numbers = {for (final (_, r) in rounds) r.number};
  String filed(String id) => lastNameFirst(reportName(source.player(id).name));
  final rows = <(String name, List<String> cells)>[];
  for (final (scope, round) in rounds) {
    final where = [
      if (hall)
        numbers.length == 1
            ? reportName(scope.name)
            : '${reportName(scope.name)}, round ${round.number}',
    ];
    final seated = {
      for (final g in round.games)
        ...[
          g.white,
          g.black,
          g.whitePartner,
          g.blackPartner,
        ].where((id) => id.isNotEmpty),
    };
    for (final id in seated) {
      final name = filed(id);
      for (final seat in roundSeats(round, id)) {
        rows.add((
          name,
          [
            name,
            ...where,
            '${seat.game.board}${scope.doubleGames ? ' / ${seat.game.leg}' : ''}',
            seat.white ? 'White' : 'Black',
            '${filed(seat.opponent)} '
                '(${chartRating(source, scope, source.player(seat.opponent))})',
          ],
        ));
      }
    }
    for (final bye in round.byes) {
      final name = filed(bye.player);
      rows.add((
        name,
        [
          name,
          ...where,
          '',
          '',
          '${bye.allocated ? 'Bye' : bye.reason} (${_halves(bye.points)})',
        ],
      ));
    }
  }
  // Stable, so a double round's two games stay in order.
  final order = {for (final (i, row) in rows.indexed) row: i};
  rows.sort((a, b) {
    final c = compareNames(a.$1, b.$1);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
  final board = hall ? 2 : 1;
  return [
    pw.Padding(
      padding: const pw.EdgeInsets.only(top: 12, bottom: 5),
      child: pw.Text(
        numbers.length == 1 ? 'Round ${numbers.single} by name' : 'By name',
        style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
      ),
    ),
    pw.TableHelper.fromTextArray(
      headers: ['Player', if (hall) 'Section', 'Board', 'Color', 'Opponent'],
      data: [for (final row in rows) row.$2],
      tableWidth: pw.TableWidth.max,
      columnWidths: {
        0: const pw.FlexColumnWidth(3),
        if (hall) 1: const pw.FlexColumnWidth(2),
        board: const pw.FixedColumnWidth(48),
        board + 1: const pw.FixedColumnWidth(48),
        board + 2: const pw.FlexColumnWidth(3),
      },
      cellAlignments: {
        0: pw.Alignment.centerLeft,
        if (hall) 1: pw.Alignment.centerLeft,
        board: pw.Alignment.center,
        board + 1: pw.Alignment.center,
        board + 2: pw.Alignment.centerLeft,
      },
      headerAlignments: {
        0: pw.Alignment.centerLeft,
        if (hall) 1: pw.Alignment.centerLeft,
        board: pw.Alignment.center,
        board + 1: pw.Alignment.center,
        board + 2: pw.Alignment.centerLeft,
      },
      border: pw.TableBorder.all(color: PdfColors.black, width: 0.6),
      cellStyle: const pw.TextStyle(fontSize: 10),
      headerStyle: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
    ),
  ];
}
