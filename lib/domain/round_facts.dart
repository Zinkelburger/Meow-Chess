import 'fide.dart';
import 'fixed_schedule.dart';
import 'model.dart';
import 'reentry.dart';

// What a posted round says about one player: where they sat, what a bye is
// marked, their score so far and their pairing number. The screen, the
// printed sheets, the scoreboard, the exports and the automation tools all
// read these, so they cannot disagree.

/// A game as one player sat at it: the color they played, their opponent
/// at that board, and the half-points their side took from it.
typedef Seat = ({Game game, bool white, String opponent, int points});

/// Where [playerId] sat in [round], legs in order. A bughouse partner plays
/// the match's second board with the other color, facing the other partner
/// (bughouse.dart), and takes the partnership's result.
List<Seat> roundSeats(Round round, String playerId) {
  Seat? seat(Game g) {
    final o = g.outcome;
    if (g.white == playerId) {
      return (game: g, white: true, opponent: g.black, points: o.whiteScore);
    }
    if (g.black == playerId) {
      return (game: g, white: false, opponent: g.white, points: o.blackScore);
    }
    if (g.whitePartner == playerId) {
      final opponent = g.blackPartner.isEmpty ? g.black : g.blackPartner;
      return (game: g, white: false, opponent: opponent, points: o.whiteScore);
    }
    if (g.blackPartner == playerId) {
      final opponent = g.whitePartner.isEmpty ? g.white : g.whitePartner;
      return (game: g, white: true, opponent: opponent, points: o.blackScore);
    }
    return null;
  }

  return [for (final g in round.games) ?seat(g)]
    ..sort((a, b) => a.game.leg.compareTo(b.game.leg));
}

/// Round [number] as [playerId] of [s] played it: with the section it was in.
/// For one who has joined since, as when sections were combined, that is the
/// section they were in then. Null when [s] has no such round and they have
/// none elsewhere.
({Section section, Round round})? roundPlayed(
  Event e,
  Section s,
  int number,
  String playerId,
) {
  bool inIt(Round r) =>
      r.byes.any((b) => b.player == playerId) ||
      roundSeats(r, playerId).isNotEmpty;
  final own = s.rounds.where((r) => r.number == number).firstOrNull;
  if ((own == null || !inIt(own)) && s.players.contains(playerId)) {
    for (final x in e.sections) {
      if (x.id == s.id) continue;
      for (final r in x.rounds) {
        if (r.number == number && inIt(r)) return (section: x, round: r);
      }
    }
  }
  return own == null ? null : (section: s, round: own);
}

/// A bye of [points] half-points as US Chess crosstables print it: B a
/// full-point bye, H a half-point bye, U zero (unpaired), with dashes where
/// an opponent number would be. A full-point bye is worth the whole round:
/// two half-points, or four in a double-game round, where anything less is
/// a part bye. The screen and the printed reports share this mark.
String byeMark(int points, {bool doubleGames = false}) => points <= 0
    ? 'U---'
    : points >= (doubleGames ? 4 : 2)
    ? 'B---'
    : 'H---';

/// Rule 28O: the wall chart shows a player's cumulative score after each
/// round, in half-points per posted round of [section], in order. A
/// bughouse partner takes the partnership's result ([roundSeats]), and a
/// re-entry that carries an earlier entry's better score (28S5) shows it
/// from the round the entries merged, as the standings count it.
/// A player moved here from another section brings the points scored there,
/// as the standings count them; one who has since left shows only what they
/// scored here. [carries] is `reentryCarries(event, section)`, for a caller
/// totalling every player of the section.
List<int> cumulativeScores(
  Event event,
  Section section,
  String playerId, {
  Map<String, ReentryCarry>? carries,
}) {
  final carry = (carries ?? reentryCarries(event, section))[playerId];
  final elsewhere = [
    if (section.players.contains(playerId))
      for (final s in event.sections)
        if (s.id != section.id)
          for (final r in s.rounds)
            if (_pointsIn(r, playerId) case final points? when points > 0)
              (r.number, points),
  ];
  final totals = <int>[];
  var total = 0;
  for (final round in section.rounds) {
    for (final bye in round.byes.where((b) => b.player == playerId)) {
      total += bye.points;
    }
    for (final seat in roundSeats(round, playerId)) {
      total += seat.points;
    }
    final carried = carry != null && round.number >= carry.through
        ? carry.carried - carry.own
        : 0;
    final latest = identical(round, section.rounds.last);
    final brought = elsewhere
        .where((x) => latest || x.$1 <= round.number)
        .fold(0, (sum, x) => sum + x.$2);
    totals.add(total + carried + brought);
  }
  return totals;
}

/// What [playerId] took from [round] in half-points, or null when they were
/// not in it.
int? _pointsIn(Round round, String playerId) {
  int? total;
  for (final b in round.byes) {
    if (b.player == playerId) total = (total ?? 0) + b.points;
  }
  for (final g in round.games) {
    if (g.white == playerId || g.whitePartner == playerId) {
      total = (total ?? 0) + g.outcome.whiteScore;
    } else if (g.black == playerId || g.blackPartner == playerId) {
      total = (total ?? 0) + g.outcome.blackScore;
    }
  }
  return total;
}

/// Whether [s] numbers its players by rating as round 1 is posted (rule
/// 28A): a US Chess Swiss that is not a side-game pool. A round robin's
/// numbers are its schedule and a ladder's are its order, so those keep the
/// section's own list, as a bughouse section does.
bool numbersByRating(Section s) =>
    pairingFormat(s) == Format.swiss && !s.sideGames && !s.fideRated;

/// The section's players highest rated first, the unrated last, and equal
/// ratings in the order they stand on the list: how the pairing engine ranks
/// them, so numbering a section this way pairs it no differently.
List<String> ratingNumbering(Event e, Section s) {
  final rating = {
    for (final id in s.players) id: e.player(id).effectivePairingRating,
  };
  final listed = {for (final (i, id) in s.players.indexed) id: i};
  return [...s.players]..sort((a, b) {
    final c = rating[b]!.compareTo(rating[a]!);
    return c != 0 ? c : listed[a]!.compareTo(listed[b]!);
  });
}

/// Each player's pairing number in [s]: their place on the section's list,
/// which is what the pairing engine, the wall chart and the printed player
/// list number them by. A US Chess Swiss is listed by rating until round 1
/// is posted; posting puts the section's list in that order, so the numbers
/// then stay as they are and later entries follow at the end (rule 28B). A
/// FIDE-rated Swiss numbers by its FIDE pairing order instead (C.04.2).
/// Results, sorting and searching never change a number.
Map<String, int> pairingNumbers(Event e, Section s) => {
  for (final (i, id)
      in (s.fideRated && pairingFormat(s) == Format.swiss
              ? [for (final p in fidePairingOrder(e, s)) p.id]
              : s.rounds.isEmpty && numbersByRating(s)
              ? ratingNumbering(e, s)
              : s.players)
          .indexed)
    id: i + 1,
};

/// Players with a game or a bye in [s] who have since left it, in the order
/// they first appear in its rounds. Their opponents' results still point at
/// them, so a chart of the section keeps a row for each.
List<String> departedPlayers(Event e, Section s) {
  final here = s.players.toSet(), known = {for (final p in e.players) p.id};
  return {
    for (final r in s.rounds) ...[
      for (final g in r.games)
        for (final id in [g.white, g.black, g.whitePartner, g.blackPartner])
          if (id.isNotEmpty) id,
      for (final b in r.byes) b.player,
    ],
  }.where((id) => !here.contains(id) && known.contains(id)).toList();
}

/// The numbers a chart of [s] uses: the [pairingNumbers], then the
/// [departedPlayers] after them.
Map<String, int> chartNumbers(Event e, Section s) {
  final numbers = pairingNumbers(e, s);
  for (final id in departedPlayers(e, s)) {
    numbers[id] = numbers.length + 1;
  }
  return numbers;
}

/// The round [playerId] is in now, or null before round 1. A Swiss is in
/// its latest round. A fixed schedule is posted whole, so theirs is the
/// first round they have not finished, even while others still play it.
Round? currentRound(Section s, String playerId) {
  if (s.rounds.isEmpty || !hasFixedSchedule(s)) return s.rounds.lastOrNull;
  bool finished(Round r) {
    final seats = roundSeats(r, playerId);
    return r.complete ||
        seats.isNotEmpty && seats.every((seat) => seat.game.outcome.resolved);
  }

  return s.rounds.where((r) => !finished(r)).firstOrNull ?? s.rounds.last;
}
