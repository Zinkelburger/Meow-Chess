import 'dart:collection';
import 'dart:math' as math;

import '../domain/eligibility.dart';
import '../domain/fide.dart';
import '../domain/model.dart';
import '../domain/pairing.dart';
import '../domain/round_facts.dart';
import '../domain/section_placement.dart' show movedOut;
import '../domain/standings.dart';
import '../domain/us_chess.dart' show compareNames, lastNameFirst;
import '../infrastructure/reports.dart' show chartRating;
import 'player_format.dart';
import 'result_format.dart';

// The rules behind the Players page and the crosstable, kept apart from
// their widgets so they can be tested without pumping one: which players
// are ticked, what the column beside the table shows, which rows are
// listed and in what order, and where the arrow keys go between score
// cells.

/// What the right-hand column shows beside the table, so the list stays in
/// view. A player's card saves its field edits on Enter, on Save, when
/// another player is opened and when the card closes; byes, section and
/// withdrawal apply at once. The names are saved with the view.
enum PlayersSide {
  newSection,
  player,
  add,
  paste,
  team,
  selection,
  ratingReview,
  done,
}

/// Where the column returns when a panel closes: the ticked players'
/// actions, then an open rating review, then nothing.
PlayersSide? restingSideFor({required bool ticked, required bool reviewing}) =>
    ticked
    ? PlayersSide.selection
    : reviewing
    ? PlayersSide.ratingReview
    : null;

/// The column a saved view reopens with: never a confirmation already
/// seen, a rating review that has ended, or actions for nobody ticked.
PlayersSide? restoredSide(
  PlayersSide? saved, {
  required bool reviewing,
  required bool ticked,
}) =>
    saved == PlayersSide.done ||
        (saved == PlayersSide.ratingReview && !reviewing) ||
        (saved == PlayersSide.selection && !ticked)
    ? null
    : saved;

/// Whether the column changes once the ticks have changed, and to what:
/// ticking shows what can be done with the ticked players, unless a form
/// is open, and unticking the last one closes those actions.
({bool change, PlayersSide? side}) sideAfterTicking(
  PlayersSide? side, {
  required bool ticked,
  required PlayersSide? resting,
}) {
  if (!ticked) {
    return side == PlayersSide.selection
        ? (change: true, side: resting)
        : (change: false, side: side);
  }
  return side == null ||
          side == PlayersSide.selection ||
          side == PlayersSide.ratingReview ||
          side == PlayersSide.done
      ? (change: true, side: PlayersSide.selection)
      : (change: false, side: side);
}

/// The ticked players, and a move or swap that was reviewed for them. One
/// click must never confirm a pending move or swap for a different group,
/// so changing the ticks drops it.
class PlayerSelection {
  final _ticked = <String>{};

  /// The ticked players, read-only: ticks change only through [tick],
  /// [clear] and [keepOnly], which drop a pending move or swap with them.
  /// The same view lives as long as the selection, since the row menu
  /// acts on it.
  late final Set<String> ticked = UnmodifiableSetView(_ticked);

  /// The row last ticked or unticked by hand, where a Shift-click range
  /// starts.
  String? anchor;

  /// A move of the ticked players waiting for a reason.
  String? moveTo;

  /// The revision the move or swap was reviewed at.
  int? moveRevision;
  bool swapping = false;

  /// Ticks or unticks [ids].
  void tick(Iterable<String> ids, bool value) {
    final before = _ticked.length;
    value ? _ticked.addAll(ids) : _ticked.removeAll(ids);
    if (_ticked.length != before) dropPending();
  }

  /// The rows a click on [id] ticks or unticks: with Shift, every row in
  /// [order] from the [anchor] to it; otherwise that row alone.
  List<String> clickRange(
    List<String> order,
    String id, {
    required bool shift,
  }) {
    final from = anchor == null ? -1 : order.indexOf(anchor!);
    final to = order.indexOf(id);
    if (shift && from >= 0 && to >= 0) {
      return order.sublist(math.min(from, to), math.max(from, to) + 1);
    }
    return [id];
  }

  /// Forgets a pending move or swap.
  void dropPending() {
    moveTo = null;
    swapping = false;
  }

  /// Unticks everyone after acting on them.
  void clear() {
    _ticked.clear();
    dropPending();
  }

  /// Unticks players who are no longer in the event, as after Undo.
  void keepOnly(Iterable<Player> players) {
    final ids = {for (final p in players) p.id};
    final before = _ticked.length;
    _ticked.removeWhere((id) => !ids.contains(id));
    if (_ticked.length != before) dropPending();
  }
}

/// Whether [p] matches the search [query]: by name, US Chess ID or team.
bool playerMatches(Player p, String query) {
  final q = query.trim().toLowerCase();
  return q.isEmpty ||
      p.name.toLowerCase().contains(q) ||
      p.memberId.contains(q) ||
      p.team.toLowerCase().contains(q);
}

/// The order the crosstable lists a section's players in. Rating order is
/// the default before and after play starts, so a row stays where the
/// director last saw it whatever the scores do; the Rank column gives the
/// place in every order.
enum CrosstableOrder {
  rating('Rating order'),
  standings('Standings order'),
  pairingNumber('Pairing number order'),
  alphabetical('Name order');

  const CrosstableOrder(this.label);
  final String label;

  /// The saved choice, or rating order for none or one this version does
  /// not know.
  static CrosstableOrder named(String? name) =>
      values.where((v) => v.name == name).firstOrNull ?? rating;
}

/// Highest rated first in [s], the way its pairing system ranks: the FIDE
/// ranking (C.04.2: rating, title, name) in a FIDE-rated section, else the
/// pairing rating with the pairing number ranking equal ratings (28A).
/// Unrated players come last.
int Function(Player, Player) ratingOrder(Event e, Section s) {
  if (s.fideRated) return (a, b) => compareFideRanking(e, s, a, b);
  final number = {for (final (i, id) in s.players.indexed) id: i};
  return (a, b) {
    final r = b.effectivePairingRating.compareTo(a.effectivePairingRating);
    if (r != 0) return r;
    final n = (number[a.id] ?? 1 << 20).compareTo(number[b.id] ?? 1 << 20);
    return n != 0 ? n : a.id.compareTo(b.id);
  };
}

/// The rows of the players table or crosstable, worked out once a build.
class RosterLayout {
  const RosterLayout({
    required this.groups,
    required this.tables,
    required this.numbers,
    required this.places,
    required this.order,
    required this.setApart,
    required this.cellGames,
    required this.rounds,
    required this.started,
    required this.prizeSection,
    required this.tiebreakColumns,
  });

  /// Each section listed with its matching players, then (with every
  /// section on screen) the players not in a section; null for those.
  final List<(Section?, List<Player>)> groups;

  /// Each paired section's standings, by player.
  final Map<String, Map<String, Standing>> tables;

  /// Pairing numbers over whole sections, whatever is listed.
  final Map<String, int> numbers;

  /// Places as the printed standings give them ([Standing.place]), over
  /// whole sections: players level on what ranks them share one.
  final Map<String, String> places;

  /// Players in on-screen order, for arrow-key movement.
  final List<Player> order;

  /// By section, where its listed players outside the rating range begin.
  /// Until a section is paired they are listed last, under one bar;
  /// sections with nobody outside the range have no entry.
  final Map<String, int> setApart;

  /// The games each listed player has a score cell for, rounds left to
  /// right: where Left and Right move.
  final Map<String, List<Game>> cellGames;

  /// Round columns in the crosstable; none on the Players page.
  final int rounds;

  /// Play has started in a section of the crosstable: rows have a place
  /// and points.
  final bool started;

  /// The section ranked plays a fixed schedule, so prize standings apply.
  final bool prizeSection;

  /// The posted tie-break methods shown beside the points, in order, once
  /// the event ranks by them.
  final List<TiebreakMethod> tiebreakColumns;

  /// How many players are listed.
  int get shown => groups.fold(0, (int n, g) => n + g.$2.length);
}

/// Each section's standings by player, kept with the event they rank, by
/// section and whether they are the prize standings. An event never changes
/// once made, so a focus change or a search keystroke does not re-rank the
/// field; each new revision is ranked afresh.
final _standingsCache = Expando<Map<(String, bool), Map<String, Standing>>>(
  'standings',
);

/// Lays out the players of [e] in section [sectionId] (every section when
/// null). The crosstable ([standingsOnly]) ranks a paired section by its
/// standings, [prizeStandings] leaving out early round-robin withdrawals,
/// and lists each section in [order]: by rating unless the director chose
/// otherwise. The Players page keeps each section's own list order.
/// Only players matching [query] are listed. While a result is being
/// entered the rows keep the [entryOrder] they had, so a score never moves
/// the row under the cursor.
RosterLayout layoutRoster(
  Event e, {
  required String? sectionId,
  required bool standingsOnly,
  required String query,
  required bool prizeStandings,
  CrosstableOrder order = CrosstableOrder.rating,
  List<String>? entryOrder,
}) {
  // With every section listed, one combined into another is left out: its
  // players and their games are in the section they are in now.
  bool viewed(Section s) =>
      sectionId == null ? !movedOut(s) : s.id == sectionId;
  // Roster setup stays separate from the crosstable on the Pairings page.
  final started =
      standingsOnly && e.sections.any((s) => s.rounds.isNotEmpty && viewed(s));
  final ranked = started;
  final rankedSection = e.sections
      .where((s) => s.rounds.isNotEmpty && viewed(s))
      .firstOrNull;
  // A FIDE-rated section ranks by its tie-breaks whatever the event does.
  final byTiebreaks = e.sections
      .where((s) => s.rounds.isNotEmpty && viewed(s) && ranksByTiebreaks(e, s))
      .firstOrNull;
  final tiebreakColumns = started && byTiebreaks != null
      ? standingsTiebreaks(e, byTiebreaks)
      : const <TiebreakMethod>[];
  // Rule 30B: a round-robin player who withdrew before half their games
  // leaves the prize standings.
  final prizeSection = rankedSection != null && hasFixedSchedule(rankedSection);
  final cached = _standingsCache[e] ??= {};
  Map<String, Standing> table(Section s, {required bool forPrizes}) =>
      cached.putIfAbsent(
        (s.id, forPrizes),
        () => Map.unmodifiable({
          for (final row in standings(e, s, forPrizes: forPrizes))
            row.player.id: row,
        }),
      );
  final tables = <String, Map<String, Standing>>{
    for (final s in e.sections)
      if (s.rounds.isNotEmpty)
        s.id: table(
          s,
          forPrizes: prizeStandings && prizeSection && hasFixedSchedule(s),
        ),
  };
  final numbers = <String, int>{}, places = <String, String>{};
  final setApart = <String, int>{};
  // While a result is entered each row keeps its place on the frozen list;
  // a row not on it goes first. Ties keep the order the rows came in.
  final frozen = entryOrder == null
      ? null
      : {for (final (i, id) in entryOrder.indexed) id: i};
  void holdOrder(List<Player> players, [int Function(Player, Player)? then]) {
    if (frozen == null && then == null) return;
    final came = {for (final (i, p) in players.indexed) p.id: i};
    players.sort((a, b) {
      var by = frozen == null
          ? 0
          : (frozen[a.id] ?? -1).compareTo(frozen[b.id] ?? -1);
      if (by == 0 && then != null) by = then(a, b);
      return by != 0 ? by : came[a.id]!.compareTo(came[b.id]!);
    });
  }

  List<Player> ordered(Section s) {
    final table = ranked ? tables[s.id] : null;
    // Numbers and places cover the whole section, whatever a search or
    // the order held during result entry shows of it.
    final numbered = pairingNumbers(e, s);
    // By pairing number, so posting round 1 moves nobody on the list. A
    // FIDE order leaves its numbers beside the section's own list.
    final players = (numbersByRating(s) ? numbered.keys : s.players)
        .map(e.player)
        .toList();
    numbers.addAll(numbered);
    final listing = <String, int>{};
    if (table != null) {
      for (final (i, row) in table.values.indexed) {
        listing[row.player.id] = i;
        places[row.player.id] = row.place;
      }
    }
    if (standingsOnly) {
      final byRating = ratingOrder(e, s);
      // Worked out once a name: the list is sorted again on every result.
      final filing = <String, String>{};
      String filed(Player p) => filing[p.id] ??= lastNameFirst(p.name);
      // Standings order is the order every report ranks in. A section
      // nobody has a place in yet is listed by rating, and so are the
      // players left out of the prize standings, who go last.
      int place(Player p) => listing[p.id] ?? s.players.length;
      final by = switch (order) {
        CrosstableOrder.rating => byRating,
        CrosstableOrder.standings => (Player a, Player b) {
          final c = place(a).compareTo(place(b));
          return c != 0 ? c : byRating(a, b);
        },
        CrosstableOrder.pairingNumber => (Player a, Player b) {
          final c = numbered[a.id]!.compareTo(numbered[b.id]!);
          return c != 0 ? c : byRating(a, b);
        },
        CrosstableOrder.alphabetical => (Player a, Player b) {
          final c = compareNames(filed(a), filed(b));
          return c != 0 ? c : byRating(a, b);
        },
      };
      players.sort(by);
    }
    final listed = players.where((p) => playerMatches(p, query)).toList();
    holdOrder(listed);
    // Until the section is paired, the entrants its rating range or the
    // play-up rule puts elsewhere go last, under one bar. An unrated
    // player the rules admit stays above it.
    if (!standingsOnly && s.rounds.isEmpty) {
      final outside = [
        for (final p in listed)
          if (eligibilityProblem(e, p, s) != null) p,
      ];
      if (outside.isNotEmpty) {
        final ids = {for (final p in outside) p.id};
        listed
          ..removeWhere((p) => ids.contains(p.id))
          ..addAll(outside);
        setApart[s.id] = listed.length - outside.length;
      }
    }
    return listed;
  }

  List<Player> unassigned() {
    final listed = e.players
        .where((p) => e.sectionOf(p.id) == null && playerMatches(p, query))
        .toList();
    // Highest rated first, under any order held during result entry.
    holdOrder(listed, (a, b) => b.rating.compareTo(a.rating));
    return listed;
  }

  final groups = <(Section?, List<Player>)>[
    for (final s in e.sections)
      if (viewed(s)) (s, ordered(s)),
    if (sectionId == null) (null, unassigned()),
  ].where((g) => g.$2.isNotEmpty || (g.$1 != null && query.isEmpty)).toList();
  final rounds = !standingsOnly
      ? 0
      : groups
            .map((g) => g.$1?.plannedRounds ?? 0)
            .fold(0, (int a, b) => a > b ? a : b);
  return RosterLayout(
    groups: groups,
    tables: tables,
    numbers: numbers,
    places: places,
    order: [for (final g in groups) ...g.$2],
    setApart: setApart,
    cellGames: {
      if (standingsOnly)
        for (final (s, players) in groups)
          if (s != null && s.format != Format.knockout)
            for (final p in players)
              p.id: [
                for (var r = 1; r <= s.rounds.length && r <= rounds; r++)
                  if (r <= s.plannedRounds) ...gamesOf(e, s, r, p.id),
              ],
    },
    rounds: rounds,
    started: started,
    prizeSection: prizeSection,
    tiebreakColumns: tiebreakColumns,
  );
}

/// [playerId]'s games in round [round] of [s], legs in order: none when
/// that round is not posted or the player has a bye in it. A bughouse
/// partner sits at the match's second board, so has the match too. A round
/// played before joining [s] counts ([roundPlayed]).
List<Game> gamesOf(Event e, Section s, int round, String playerId) => [
  for (final seat in seatsOf(e, s, round, playerId)) seat.game,
];

/// Where [playerId] sat in round [round] of [s] ([roundSeats]).
List<Seat> seatsOf(Event e, Section s, int round, String playerId) {
  final at = roundPlayed(e, s, round, playerId);
  return at == null ? const [] : roundSeats(at.round, playerId);
}

/// What a crosstable cell says under its score: the color played and the
/// opponent's pairing number, as "W12", or the color alone for an opponent
/// without one in [numbers], those of the section the row is in: another
/// section's number would name somebody else here.
String seatCaption(Seat seat, Map<String, int> numbers) =>
    '${seat.white ? 'W' : 'B'}${numbers[seat.opponent] ?? ''}';

/// Whether [playerId] takes White's result at [game]: White, or White's
/// bughouse partner, who takes the partnership's result.
bool scoresAsWhite(Game game, String playerId) =>
    game.white == playerId || game.whitePartner == playerId;

/// Fixed column widths, before text scaling, keep the table narrow and
/// aligned.
abstract final class RosterColumns {
  static const check = 40.0,
      rank = 44.0,
      number = 28.0,
      name = 280.0,
      rating = 64.0,
      preview = 132.0,
      proposal = 192.0,
      choice = 176.0,
      uscfName = 200.0,
      membership = 216.0,
      note = 240.0,
      id = 100.0,
      round = 40.0,
      points = 40.0,
      tiebreak = 56.0;

  /// A crosstable short of room: the least a name gets, and a round's column
  /// (one game to a round).
  static const shortName = 150.0, shortRound = 32.0;

  /// The least a name gets on the Players page, where the last columns would
  /// otherwise be off the edge.
  static const leastName = 170.0;
}

/// Which of a row of columns, by their [widths], show in [room]: the first
/// and the last. [startingAt] begins with one column and [endingAt] ends with
/// it; room left over at the table's edge goes to the columns before or
/// after. One column always shows.
abstract final class ColumnWindow {
  static (int, int) startingAt(List<double> widths, double room, int from) =>
      _grow(widths, room, from.clamp(0, widths.length - 1), forward: true);

  static (int, int) endingAt(List<double> widths, double room, int to) =>
      _grow(widths, room, to.clamp(0, widths.length - 1), forward: false);

  static (int, int) _grow(
    List<double> widths,
    double room,
    int at, {
    required bool forward,
  }) {
    var first = at, last = at, left = room - widths[at];
    void after() {
      while (last + 1 < widths.length && widths[last + 1] <= left) {
        left -= widths[++last];
      }
    }

    void before() {
      while (first > 0 && widths[first - 1] <= left) {
        left -= widths[--first];
      }
    }

    forward ? after() : before();
    // Only at the edge: elsewhere the leftover belongs to the names.
    if (forward && last == widths.length - 1) before();
    if (!forward && first == 0) after();
    return (first, last);
  }
}

/// Which columns the players table or crosstable shows, worked out once a
/// build so the column header, each section's header, every row and the
/// table's width all agree.
final class ShownColumns {
  const ShownColumns({
    required this.checkbox,
    required this.scores,
    required this.wideName,
    required this.ids,
    required this.rating,
    required this.fide,
    required this.review,
    required this.choice,
    required this.ratingPreview,
    required this.membership,
    required this.note,
    required this.rounds,
    required this.tiebreaks,
    this.rank = true,
    this.roundWidth = RosterColumns.round,
    this.window,
  });

  /// The columns of the crosstable ([standingsOnly]) or the Players page.
  /// [checkboxes]: the view has its own column beside the table, where the
  /// ticked players' actions show; a crosstable embedded in Pairings opens
  /// players in its parent instead, so it has no tick boxes and stays one
  /// Tab stop. [started]: play has begun in a section shown, so rows are
  /// ranked with points. [reviewing]: a US Chess rating review is open.
  /// [ratingChoices]: someone listed, not yet paired, has both an entered
  /// rating and a US Chess supplement rating to choose between. [showIds] is the
  /// TD's choice, [usChessView] that something listed is US Chess rated and
  /// [fideListed] that something listed is FIDE rated. [notes]: some player
  /// in the event came with a registration note.
  factory ShownColumns.of({
    required bool standingsOnly,
    required bool checkboxes,
    required bool started,
    required bool reviewing,
    required bool ratingChoices,
    required bool ratingPreview,
    required bool showIds,
    required bool usChessView,
    required bool fideListed,
    required int rounds,
    required List<TiebreakMethod> tiebreaks,
    bool notes = true,
  }) {
    // The roster columns are for setting up, not for the crosstable.
    final roster = !standingsOnly;
    return ShownColumns(
      checkbox: checkboxes,
      // The crosstable keeps their room before round 1, so pairing it moves
      // no column.
      scores: started || standingsOnly,
      wideName: roster,
      // A rating review compares IDs, so it always shows them.
      ids: roster && (reviewing || (showIds && usChessView)),
      rating: roster && (usChessView || reviewing),
      fide: roster && fideListed,
      review: reviewing,
      // The review has its own tick boxes for the same two ratings.
      choice: roster && usChessView && ratingChoices && !reviewing,
      ratingPreview: ratingPreview,
      membership: roster && usChessView,
      note: roster && notes,
      rounds: rounds,
      tiebreaks: started ? tiebreaks : const [],
    );
  }

  /// The tick box, before everything else.
  final bool checkbox;

  /// [rank] before the number, then points and [tiebreaks] after the rounds.
  final bool scores;

  /// Left out of a crosstable short of room, whose cells name opponents by
  /// their numbers.
  final bool rank;

  /// The Players page gives names more room than the crosstable.
  final bool wideName;

  /// US Chess ID, US Chess rating, and FIDE ID with the FIDE rating.
  final bool ids, rating, fide;

  /// The proposed US Chess rating and the US Chess name, during a review.
  final bool review;

  /// The US Chess supplement rating beside the entered one, ticked when it
  /// is the rating in use.
  final bool choice;
  final bool ratingPreview;

  /// US Chess membership expiry, and the registration note.
  final bool membership, note;

  /// Round columns; none on the Players page.
  final int rounds;
  final List<TiebreakMethod> tiebreaks;

  /// The width of a round's column.
  final double roundWidth;

  /// The first and last shown of the rounds and then the tie-breaks, counted
  /// together from 0, where there is no room for them all.
  final (int, int)? window;

  bool _shown(int column) => switch (window) {
    null => true,
    (final first, final last) => column >= first && column <= last,
  };

  /// The rounds and the tie-breaks with a column on screen.
  List<int> get shownRounds => [
    for (var r = 1; r <= rounds; r++)
      if (_shown(r - 1)) r,
  ];
  List<TiebreakMethod> get shownTiebreaks => [
    for (final (i, m) in tiebreaks.indexed)
      if (_shown(rounds + i)) m,
  ];

  /// Whether columns are left out before those shown, or after.
  bool get earlier => switch (window) {
    null => false,
    (final first, _) => first > 0,
  };
  bool get later => switch (window) {
    null => false,
    (_, final last) => last < rounds + tiebreaks.length - 1,
  };

  /// What the window shows, in words; null when nothing is left out.
  String? get windowText {
    if (!earlier && !later) return null;
    final shown = shownRounds;
    if (shown.isEmpty) return 'Tie-breaks';
    final what = shown.length == 1
        ? 'Round ${shown.single} of $rounds'
        : 'Rounds ${shown.first}–${shown.last} of $rounds';
    return shownTiebreaks.isEmpty ? what : '$what, tie-breaks';
  }

  /// These columns in a crosstable [room] wide, before text scaling. When
  /// they do not all fit, the rank goes and the rounds narrow; when
  /// that is not enough only the latest rounds show, up to [current], the one
  /// being played. The points always do. [round] is one the director asked to
  /// see; [from] the column they paged to. With [doubleGames] a round's cell
  /// holds two boxes, so it cannot narrow.
  ShownColumns fitted(
    double room, {
    required int current,
    int? round,
    int? from,
    bool doubleGames = false,
  }) {
    if (width <= room || rounds == 0) return this;
    final roundWidth = doubleGames
        ? RosterColumns.round
        : RosterColumns.shortRound;
    ShownColumns sized((int, int)? window) => ShownColumns(
      checkbox: checkbox,
      scores: scores,
      wideName: wideName,
      ids: ids,
      rating: rating,
      fide: fide,
      review: review,
      choice: choice,
      ratingPreview: ratingPreview,
      membership: membership,
      note: note,
      rounds: rounds,
      tiebreaks: tiebreaks,
      rank: false,
      roundWidth: roundWidth,
      window: window,
    );
    final all = sized(null);
    if (all.width <= room) return all;
    final widths = all._widths, free = all._roomFor(room);
    if (from != null) {
      return sized(ColumnWindow.startingAt(widths, free, from));
    }
    final latest = ColumnWindow.endingAt(
      widths,
      free,
      current.clamp(1, rounds) - 1,
    );
    return sized(
      round != null && round - 1 < latest.$1
          ? ColumnWindow.startingAt(widths, free, round - 1)
          : latest,
    );
  }

  /// The column [fitted] pages from for those before the ones shown, for
  /// those after, and to bring [round] on screen (null when it is).
  int earlierFrom(double room) =>
      ColumnWindow.endingAt(_widths, _roomFor(room), window!.$1 - 1).$1;
  int get laterFrom => window!.$2 + 1;
  int? fromFor(int round, double room) => switch (window) {
    (final first, _) when round - 1 < first => round - 1,
    (_, final last) when round - 1 > last => ColumnWindow.endingAt(
      _widths,
      _roomFor(room),
      round - 1,
    ).$1,
    _ => null,
  };

  /// The width of every round's and tie-break's column, shown or not.
  List<double> get _widths => [
    for (var r = 0; r < rounds; r++) roundWidth,
    for (final _ in tiebreaks) RosterColumns.tiebreak,
  ];

  /// What the other columns leave of [room] for the rounds and tie-breaks.
  double _roomFor(double room) =>
      room -
      (width -
          shownRounds.length * roundWidth -
          shownTiebreaks.length * RosterColumns.tiebreak);

  /// The table's width before text scaling.
  double get width =>
      (checkbox ? RosterColumns.check : 0) +
      (scores && rank ? RosterColumns.rank : 0) +
      RosterColumns.number +
      (wideName
          ? RosterColumns.name
          : rank
          ? 160
          : RosterColumns.shortName) +
      (ids ? RosterColumns.id : 0) +
      (rating ? RosterColumns.rating : 0) +
      (fide ? RosterColumns.id + RosterColumns.rating : 0) +
      (review ? RosterColumns.proposal + RosterColumns.uscfName : 0) +
      (choice ? RosterColumns.choice : 0) +
      (ratingPreview ? RosterColumns.preview : 0) +
      (membership ? RosterColumns.membership : 0) +
      (note ? RosterColumns.note : 0) +
      shownRounds.length * roundWidth +
      (scores ? RosterColumns.points : 0) +
      shownTiebreaks.length * RosterColumns.tiebreak +
      28;
}

/// The score cells of [round], top to bottom: each listed player's games
/// that round, in [order]. Up, Down and Enter move through them.
List<(Player, Game)> roundCells(
  List<Player> order,
  Event pairingEvent,
  int round,
) => [
  for (final p in order)
    if (pairingEvent.sectionOf(p.id) case final section?)
      for (final g in gamesOf(pairingEvent, section, round, p.id)) (p, g),
];

/// Where [player]'s cell for [gameId] is among [cells]; -1 when it is not.
int cellIndex(List<(Player, Game)> cells, String player, String gameId) =>
    cells.indexWhere((x) => x.$1.id == player && x.$2.id == gameId);

/// What [p]'s cell for round [r] of [s] says, and its tooltip: a bye's
/// mark, or a dash before pairing; a game's opponent, colour and result,
/// or that it has none yet. Played games show score boxes, so only a bye
/// needs a mark. Opponents are looked up in [e].
(String, String) roundCellText(Event e, Player p, Section? s, int r) {
  final played = s != null && r <= s.rounds.length;
  final bye = played ? null : p.byes[r];
  return played
      ? _playedText(e, s, r, p.id)
      : bye != null
      ? (
          byeMark(bye, doubleGames: s?.doubleGames ?? false),
          'Round $r: ${halves(bye)}-point bye requested',
        )
      : ('—', 'Round $r: not paired yet.');
}

/// A posted round's bye mark, and a tooltip naming each opponent.
(String, String) _playedText(Event e, Section s, int number, String pid) {
  final at = roundPlayed(e, s, number, pid);
  if (at == null) return ('', '');
  final round = at.round;
  final bye = round.byes.where((b) => b.player == pid).firstOrNull;
  if (bye != null) {
    return (
      byeMark(bye.points, doubleGames: at.section.doubleGames),
      'Round $number: ${bye.reason}',
    );
  }
  final seats = roundSeats(round, pid);
  if (seats.isEmpty) return ('', '');
  String against(Seat seat) {
    final g = seat.game, o = e.player(seat.opponent);
    final result = switch (scoreMark(g.outcome, white: scoresAsWhite(g, pid))) {
      _ when !g.outcome.resolved => '',
      '1' => '1 (won) ',
      '0' => '0 (lost) ',
      '½' => '½ (drew) ',
      'X' => 'X (won by forfeit) ',
      _ => 'F (forfeited) ',
    };
    final pending = g.outcome.resolved
        ? ''
        : g.outcome == Outcome.unreported
        ? ', no result yet'
        : ', ${g.outcome.label.toLowerCase()}';
    return '${result}vs ${o.name} (${ratingText(o.rating)}) as ${seat.white ? 'White' : 'Black'}$pending';
  }

  final tip = 'Round $number: ${seats.map(against).join('; ')}';
  // Played games show score boxes; only a bye needs a mark.
  return ('', tip);
}

/// Round by round, whom [playerId] has met in [s]: the score as the
/// crosstable marks it, the color, and the opponent with their rating. A bye
/// says what it was; a round before they joined, or not paired, is left out.
List<({int round, String mark, String color, String opponent})> playerGames(
  Event e,
  Section s,
  String playerId,
) => [
  for (final r in s.rounds) ...[
    for (final seat in roundSeats(r, playerId))
      (
        round: r.number,
        mark: switch (scoreMark(
          seat.game.outcome,
          white: scoresAsWhite(seat.game, playerId),
        )) {
          '' => '—',
          final mark => mark,
        },
        color: seat.white ? 'White' : 'Black',
        opponent:
            '${e.player(seat.opponent).name} '
            '(${chartRating(e, s, e.player(seat.opponent))})',
      ),
    for (final b in r.byes)
      if (b.player == playerId)
        (
          round: r.number,
          mark: halves(b.points),
          color: '',
          opponent: b.allocated ? 'Bye' : b.reason,
        ),
  ],
];

/// The focus key of [player]'s score cell for [gameId].
String cellKey(String gameId, String player) => '$gameId-$player';

/// The one score cell Tab enters the crosstable at, among the cells of the
/// players in [order] ([cellGames]): the [active] one while it is listed,
/// else the first missing a result, else the first. Null when there are no
/// cells.
String? entryCellFor(
  List<Player> order,
  Map<String, List<Game>> cellGames,
  String? active,
) {
  String? first, missing;
  for (final p in order) {
    for (final g in cellGames[p.id] ?? const <Game>[]) {
      final key = cellKey(g.id, p.id);
      if (key == active) return key;
      first ??= key;
      if (!g.outcome.resolved) missing ??= key;
    }
  }
  return missing ?? first;
}

/// After a result in cell [index] of [cells]: the next cell still missing a
/// result, wrapping round, by the results now in [outcomeOf].
(Player, Game)? nextMissingCell(
  List<(Player, Game)> cells,
  int index,
  String gameId,
  Outcome Function(String gameId) outcomeOf,
) => [
  ...cells.skip(index + 1),
  ...cells.take(index),
].where((x) => x.$2.id != gameId && !outcomeOf(x.$2.id).resolved).firstOrNull;

/// A key on a crosstable score cell, as the cells read it.
enum CellKey {
  up,
  down,
  left,
  right,
  enter,

  /// Space: the player's details.
  details,
  other;

  bool get arrow => this == up || this == down || this == left || this == right;
}

/// The facts about one key event that decide what a score cell does.
class CellKeyPress {
  const CellKeyPress(
    this.key, {
    this.release = false,
    this.repeat = false,
    this.modified = false,
    this.shift = false,
    this.outcome,
    this.printable = false,
  });
  final CellKey key;

  /// A key coming up, or held down.
  final bool release, repeat;

  /// Control, Command or Alt is held.
  final bool modified;
  final bool shift;

  /// The result the key enters for the cell's player, if it is a result key.
  final Outcome? outcome;

  /// The key types a visible character.
  final bool printable;

  /// Not a key the cell takes, so it goes on to the shortcuts above: a key
  /// coming up, one held with Control, Command or Alt, or a held key that
  /// is not an arrow. Holding an arrow keeps moving; holding a result key
  /// enters it once. The board grid beside the crosstable swallows any
  /// other held key; the crosstable lets it pass on.
  bool get passesOn => release || modified || (repeat && !key.arrow);
}

/// What a key on a score cell does.
sealed class CellKeyAction {
  const CellKeyAction();
}

/// Not the cell's key: it goes on to the shortcuts above.
final class CellKeyIgnored extends CellKeyAction {
  const CellKeyIgnored();
}

/// Taken, and nothing happens: an arrow at the edge, or a result key while
/// one is being saved.
final class CellKeySwallowed extends CellKeyAction {
  const CellKeySwallowed();
}

/// Focus moves to [player]'s cell for [game].
final class CellMove extends CellKeyAction {
  const CellMove(this.player, this.game);
  final String player;
  final Game game;
}

final class CellShowPlayer extends CellKeyAction {
  const CellShowPlayer();
}

/// A printable key that is not a result: say which keys are.
final class CellRefuse extends CellKeyAction {
  const CellRefuse();
}

/// A result key: takes down a "not a result key" hint, and enters
/// [outcome] unless another result is still being saved ([save] false).
final class CellEnter extends CellKeyAction {
  const CellEnter(this.outcome, {required this.save});
  final Outcome outcome;
  final bool save;
}

/// What [press] does on [player]'s cell for [game]. Up, Down and Enter move
/// through the round's [cells] (Shift goes up); Left and Right move to the
/// same player's game in the round before or after, among [games]. Holding
/// an arrow keeps moving; holding a result key enters it once. Nothing is
/// saved while [entering] another result.
CellKeyAction cellKeyAction(
  CellKeyPress press, {
  required String player,
  required Game game,
  required List<(Player, Game)> cells,
  required List<Game> games,
  required bool entering,
}) {
  if (press.passesOn) return const CellKeyIgnored();
  final index = cellIndex(cells, player, game.id);
  if (press.key == CellKey.up ||
      press.key == CellKey.down ||
      press.key == CellKey.enter) {
    final next = index + (press.key == CellKey.up || press.shift ? -1 : 1);
    return next >= 0 && next < cells.length
        ? CellMove(cells[next].$1.id, cells[next].$2)
        : const CellKeySwallowed();
  }
  if (press.key.arrow) {
    final at = games.indexWhere((g) => g.id == game.id);
    final next = at + (press.key == CellKey.left ? -1 : 1);
    return at >= 0 && next >= 0 && next < games.length
        ? CellMove(player, games[next])
        : const CellKeySwallowed();
  }
  if (press.key == CellKey.details) return const CellShowPlayer();
  final outcome = press.outcome;
  if (outcome == null) {
    return press.printable ? const CellRefuse() : const CellKeyIgnored();
  }
  return CellEnter(outcome, save: !entering);
}

/// What the players table or crosstable remembers between visits, saved as
/// a map whose keys and order stay as older versions wrote them.
class SavedPlayersView {
  const SavedPlayersView({
    this.search = '',
    this.open,
    this.side,
    this.selected = const [],
    this.activeResult,
    this.showRatingPreview = false,
    this.prizeStandings = false,
    this.moveTo,
    this.moveRevision,
    this.swapping = false,
    this.moveReason = '',
    this.scroll = 0,
  });

  /// Reads a saved map, as older versions wrote it too. The scroll offset
  /// is read with [scrollOf] once the table is laid out.
  factory SavedPlayersView.fromMap(
    Map<String, dynamic> saved,
  ) => SavedPlayersView(
    search: saved['search'] as String? ?? '',
    open: saved['open'] as String?,
    side: PlayersSide.values.where((v) => v.name == saved['side']).firstOrNull,
    selected: (saved['selected'] as List? ?? []).whereType<String>().toList(),
    activeResult: saved['activeResult'] as String?,
    showRatingPreview: saved['showRatingPreview'] == true,
    prizeStandings: saved['prizeStandings'] == true,
    moveTo: saved['moveTo'] as String?,
    moveRevision: (saved['moveRevision'] as num?)?.toInt(),
    swapping: saved['swapping'] == true,
    moveReason: saved['moveReason'] as String? ?? '',
  );

  static double scrollOf(Map<String, dynamic> saved) =>
      (saved['scroll'] as num? ?? 0).toDouble();

  final String search;
  final String? open;
  final PlayersSide? side;
  final List<String> selected;
  final String? activeResult;
  final bool showRatingPreview, prizeStandings;
  final String? moveTo;
  final int? moveRevision;
  final bool swapping;
  final String moveReason;
  final double scroll;

  /// The revision is kept only while a move or swap waits on it.
  Map<String, Object?> toMap() => {
    'search': search,
    'open': open,
    'side': side?.name,
    'selected': selected,
    'activeResult': activeResult,
    'showRatingPreview': showRatingPreview,
    'prizeStandings': prizeStandings,
    'moveTo': moveTo,
    'moveRevision': moveTo != null || swapping ? moveRevision : null,
    'swapping': swapping,
    'moveReason': moveReason,
    'scroll': scroll,
  };
}
