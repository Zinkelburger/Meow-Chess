import 'model.dart';
import 'fixed_schedule.dart';
import 'reentry.dart';
import 'tiebreaks.dart';

export 'reentry.dart';
export 'tiebreaks.dart';

class Standing {
  const Standing(
    this.player,
    this.points,
    this.buchholz,
    this.sonneborn,
    this.played, {
    this.rank = 0,
    this.tied = false,
    this.tiebreaks = const [],
  });
  final Player player;

  /// [buchholz] is the played opponents' final scores (half-points) and
  /// [sonneborn] is Sonneborn–Berger in quarter-points, kept for callers
  /// that print them; the ranking itself uses [tiebreaks].
  final int points, buchholz, sonneborn, played, rank;

  /// Another row shares [rank].
  final bool tied;

  /// The place as every list shows it: `3`, or `T-3` when it is shared.
  String get place => tied ? 'T-$rank' : '$rank';

  /// Rule 34: the posted tie-break methods, in order, with this row's value
  /// for each. Empty when the row was built without them.
  final List<TiebreakValue> tiebreaks;

  Standing withRank(int rank, {bool tied = false}) => Standing(
    player,
    points,
    buchholz,
    sonneborn,
    played,
    rank: rank,
    tied: tied,
    tiebreaks: tiebreaks,
  );

  /// The value of one method, or null when it is not in the posted order.
  TiebreakValue? tiebreak(TiebreakMethod method) =>
      tiebreaks.where((t) => t.method == method).firstOrNull;
}

/// The tie-break methods [section] ranks by, in posted order (rule 34B).
/// A FIDE-rated section ranks by the FIDE order (C.07).
List<TiebreakMethod> standingsTiebreaks(Event event, Section section) =>
    section.fideRated
    ? fideSectionTiebreaks(event, section)
    : sectionTiebreaks(event, pairingFormat(section));

/// Whether [section]'s places are decided by the tie-breaks: when the event
/// ranks by them, and always in a FIDE-rated section (C.07 2.1). Otherwise
/// players equal on points share a place, whatever order they are listed in.
bool ranksByTiebreaks(Event event, Section section) =>
    event.useTiebreaks || section.fideRated;

/// Whether two adjacent rows share a place: equal points and, when
/// [tiebreaks] rank, equal on every posted method.
bool sharePlace(Standing a, Standing b, {required bool tiebreaks}) {
  if (a.points != b.points) return false;
  if (!tiebreaks) return true;
  if (a.tiebreaks.length != b.tiebreaks.length) return false;
  for (var i = 0; i < a.tiebreaks.length; i++) {
    if (a.tiebreaks[i].value != b.tiebreaks[i].value) return false;
  }
  return true;
}

/// Number sorted [rows] 1, 2, 2, 4 … sharing a place per [sharePlace].
List<Standing> rankStandings(List<Standing> rows, {required bool tiebreaks}) {
  final ranked = <Standing>[];
  bool shared(int i) =>
      i > 0 &&
      i < rows.length &&
      sharePlace(rows[i], rows[i - 1], tiebreaks: tiebreaks);
  var rank = 1;
  for (var i = 0; i < rows.length; i++) {
    if (!shared(i)) rank = i + 1;
    ranked.add(rows[i].withRank(rank, tied: shared(i) || shared(i + 1)));
  }
  return ranked;
}

/// Points first, then the posted rule 34 tie-breaks in order. The rows are
/// always listed in that order, so an indivisible prize goes to the first
/// eligible one (rule 34A); whether equal scores also share a place is
/// [ranksByTiebreaks]'s answer (or when pairing asks, never). Forfeits and
/// byes contribute points, never fictional opponents; the tie-break
/// adjustments for unplayed games are rule 34E1's and 34E3's.
///
/// [tiebreaks] replaces the posted methods, for a caller that needs other
/// values per player (team tie-breaks total the counting players' values,
/// Scholastic Regulations 12.3.3); rows then rank by those methods.
List<Standing> standings(
  Event event,
  Section section, {
  bool forPairing = false,
  bool forPrizes = false,
  List<TiebreakMethod>? tiebreaks,
}) {
  final excluded = <String>{};
  if (forPrizes &&
      !section.sideGames &&
      section.players.length >= 2 &&
      hasFixedSchedule(section)) {
    // Count actual opponents in the planned schedule; odd fields have sit-outs.
    final scheduled = scheduledGames(section);
    for (final id in section.players) {
      final played = section.rounds
          .expand((r) => r.games)
          .where((g) => g.outcome.played && (g.white == id || g.black == id))
          .length;
      if (event.player(id).withdrawn && played * 2 < (scheduled[id] ?? 0)) {
        excluded.add(id);
      }
    }
  }
  bool contributes(Game g) =>
      !excluded.contains(g.white) && !excluded.contains(g.black);
  // Rule 15I / 22C5: prizes may count a different result from the one on
  // the wall chart and the rating report.
  Outcome outcomeOf(Game g) => forPairing && !g.outcome.resolved
      ? g.pairingAssumption ?? g.outcome
      : forPrizes
      ? g.prizeOutcome ?? g.outcome
      : g.outcome;
  final scores = <String, int>{for (final p in event.players) p.id: 0};
  for (final s in event.sections) {
    for (final r in s.rounds) {
      for (final b in r.byes) {
        scores[b.player] = scores[b.player]! + b.points;
      }
      for (final g in r.games) {
        if (!contributes(g)) continue;
        final outcome = outcomeOf(g);
        scores[g.white] = scores[g.white]! + outcome.whiteScore;
        scores[g.black] = scores[g.black]! + outcome.blackScore;
        // Bughouse: the match result belongs to both partners.
        if (g.whitePartner.isNotEmpty) {
          scores[g.whitePartner] =
              (scores[g.whitePartner] ?? 0) + outcome.whiteScore;
        }
        if (g.blackPartner.isNotEmpty) {
          scores[g.blackPartner] =
              (scores[g.blackPartner] ?? 0) + outcome.blackScore;
        }
      }
    }
  }
  // Rule 28S5: a re-entry carries the better score of its entries; its
  // opponents see that entry's score (34H b).
  final carries = reentryCarries(event, section, outcomeOf: outcomeOf);
  for (final MapEntry(key: id, value: c) in carries.entries) {
    scores[id] = scores[id]! + c.carried - c.own;
  }
  final ids = section.players.where((id) => !excluded.contains(id)).toList();
  final methods = tiebreaks ?? standingsTiebreaks(event, section);
  final values = tiebreakValues(
    event: event,
    section: section,
    players: ids,
    methods: methods,
    scores: scores,
    outcomeOf: outcomeOf,
    counts: contributes,
  );
  final rows = ids.map((id) {
    var bh = 0, sb = 0, played = 0;
    for (final g in event.games.where(
      (g) =>
          contributes(g) &&
          outcomeOf(g).played &&
          (g.white == id ||
              g.black == id ||
              g.whitePartner == id ||
              g.blackPartner == id),
    )) {
      // A bughouse partner's opponent is the other partnership; either of
      // its players carries the partnership's score.
      final asWhite = g.white == id || g.whitePartner == id;
      final opponent = asWhite ? g.black : g.white;
      final outcome = outcomeOf(g);
      bh += scores[opponent]!;
      sb +=
          scores[opponent]! *
          (asWhite ? outcome.whiteScore : outcome.blackScore);
      played++;
    }
    return Standing(
      event.player(id),
      scores[id]!,
      bh,
      sb,
      played,
      tiebreaks: values[id]!,
    );
  }).toList();
  // Partners level on everything stay together, under the first of the two.
  final pairName = <String, String>{
    for (final pair in section.partners)
      for (final id in pair)
        id: ([for (final x in pair) event.player(x).name]..sort()).first,
  };
  String listed(Standing r) => pairName[r.player.id] ?? r.player.name;
  rows.sort((a, b) {
    for (final c in [
      b.points.compareTo(a.points),
      for (var i = 0; i < methods.length; i++)
        b.tiebreaks[i].value.compareTo(a.tiebreaks[i].value),
      if (pairName.isNotEmpty) listed(a).compareTo(listed(b)),
      a.player.name.compareTo(b.player.name),
      a.player.id.compareTo(b.player.id),
    ]) {
      if (c != 0) return c;
    }
    return 0;
  });
  return rankStandings(
    rows,
    tiebreaks: forPairing || ranksByTiebreaks(event, section),
  );
}
