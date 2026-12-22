import '../domain/fixed_schedule.dart' show pairingFormat;
import '../domain/model.dart';
import '../infrastructure/reports.dart' show cumulativeScores;
import 'player_format.dart' show halves;

/// Why a player is paired as they are this round, for the player who asks:
/// where they and the opponent stood, and what the pairing itself recorded
/// about either of them.
class PairingReasons {
  const PairingReasons(this.round, this.summary, this.facts, this.reasons);
  final int round;

  /// `Black against Ann Lee, board 4`, or the bye.
  final String summary;

  /// Label and value, in reading order.
  final List<(String, String)> facts;
  final List<String> reasons;
}

/// The reasons for [playerId] in the latest round of [s]; null before a
/// round is paired, or when they are not in it.
PairingReasons? pairingReasons(Event e, Section s, String playerId) {
  if (s.rounds.isEmpty || s.format == Format.ladder || s.sideGames) return null;
  final round = s.rounds.last;
  final game = round.games
      .where((g) => g.white == playerId || g.black == playerId)
      .firstOrNull;
  if (game == null) {
    final bye = round.byes.where((b) => b.player == playerId).firstOrNull;
    if (bye == null) return null;
    final lines = _linesNaming(e, round, [playerId]);
    return PairingReasons(
      round.number,
      '${halves(bye.points)}-point bye',
      const [],
      lines.isEmpty ? [bye.reason] : lines,
    );
  }
  final white = game.white == playerId;
  final other = white ? game.black : game.white;
  String standing(String id) {
    final before = cumulativeScores(e, s, id);
    final n = s.rounds.length;
    final score = n < 2 ? 0 : before[n - 2];
    final colors = _colorsBefore(s, id);
    return '${halves(score)} points · '
        '${colors.isEmpty ? 'no colors yet' : 'colors $colors'}';
  }

  final fixed = !const [
    Format.swiss,
    Format.bughouse,
  ].contains(pairingFormat(s));
  final lines = _linesNaming(e, round, [playerId, other]);
  return PairingReasons(
    round.number,
    '${white ? 'White' : 'Black'} against ${e.player(other).name}, '
    'board ${game.board}',
    [
      ('Before the round', standing(playerId)),
      (e.player(other).name, standing(other)),
    ],
    [
      ...lines,
      if (lines.isEmpty)
        fixed
            ? 'The schedule sets the opponents and the colors here, whatever '
                  'the scores.'
            : round.number == 1
            ? 'Round 1 pairs the upper half of the ratings against the lower '
                  'half, colors alternating down the boards.'
            : 'Paired by score, then rating; no exception was recorded for '
                  'either player. Color goes to whoever is due it more: first '
                  'to even out White and Black, then to alternate.',
    ],
  );
}

/// The colors [id] has played in [s] before its latest round, as `W B B`. A
/// forfeit is no color.
String _colorsBefore(Section s, String id) => [
  for (final r in s.rounds.take(s.rounds.length - 1))
    for (final g in r.games)
      if (g.outcome.played && (g.white == id || g.black == id))
        g.white == id ? 'W' : 'B',
].join(' ');

/// What [round] recorded about any of [ids], by name. Lines that list a
/// whole group explain nobody in particular.
List<String> _linesNaming(Event e, Round round, List<String> ids) {
  final names = [for (final id in ids) e.player(id).name.trim()];
  bool names_(String line, String name) =>
      name.isNotEmpty &&
      RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])',
        unicode: true,
      ).hasMatch(line);
  return [
    for (final line in round.explanations)
      if (line.length <= 400 && names.any((n) => names_(line, n))) line,
  ];
}
