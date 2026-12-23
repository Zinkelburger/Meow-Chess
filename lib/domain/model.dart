import 'dart:convert';
import 'dart:math' show max;

import 'bye_policy.dart';
import 'fide.dart';
import 'prizes.dart';
import 'section_settings.dart';
import 'tiebreaks.dart' show tiebreakMethod;
import 'us_chess.dart';

export 'bye_policy.dart' show ByePolicy;
export 'prizes.dart' show Prize, PrizeKind, PrizeTable;
export 'section_settings.dart';

/// Scores are stored as integer half-points. IDs never depend on list order.
String scoreText(int halves) =>
    halves.isEven ? '${halves ~/ 2}' : '${halves ~/ 2}.5';
typedef Json = Map<String, dynamic>;
const _unset = Object();

/// How a section is paired. The first three are the common formats; the
/// rest are the rulebook's and the club scene's rarer ones, offered behind
/// "Other format" in the section panel.
enum Format {
  quad,
  swiss,
  roundRobin,

  /// Two sides (teams) where every player meets every opposing player on a
  /// fixed table; rounds = boards. Side A is [Section.homeTeam].
  scheveningen,

  /// A single-elimination bracket of mini-matches ([Section.bracket]).
  knockout,

  /// A standing challenge list: positions are the order of
  /// [Section.players]; games are recorded by hand and swap positions.
  ladder,

  /// Two-player partnerships paired as a Swiss on match score; always
  /// unrated ([Section.partners]).
  bughouse;

  /// The label a director sees.
  String get label => switch (this) {
    quad => 'Quads',
    swiss => 'Swiss',
    roundRobin => 'Round robin',
    scheveningen => 'Scheveningen',
    knockout => 'Knockout',
    ladder => 'Ladder',
    bughouse => 'Bughouse',
  };

  /// The three everyday formats sit on the format row; the others are
  /// disclosed behind "Other format".
  bool get common => index <= roundRobin.index;
}

enum Outcome {
  unreported,
  whiteWin,
  draw,
  blackWin,
  whiteForfeit,
  blackForfeit,
  doubleForfeit,
  unfinished,
  disputed,

  /// Played games scored unusually, as an arbiter's penalty can leave them
  /// (FIDE VCL.13): ½–0, 0–½ and a played 0–0. US Chess cannot report
  /// them, so only sections it does not rate use them ([unusual]).
  whiteHalf,
  blackHalf,
  bothLose;

  bool get resolved => ![unreported, unfinished, disputed].contains(this);
  bool get played =>
      [whiteWin, draw, blackWin, whiteHalf, blackHalf, bothLose].contains(this);

  /// A played result whose scores do not add up to one game.
  bool get unusual => [whiteHalf, blackHalf, bothLose].contains(this);
  int get whiteScore => switch (this) {
    whiteWin || whiteForfeit => 2,
    draw || whiteHalf => 1,
    _ => 0,
  };
  int get blackScore => switch (this) {
    blackWin || blackForfeit => 2,
    draw || blackHalf => 1,
    _ => 0,
  };
  String get label => switch (this) {
    unreported => '—',
    whiteWin => '1–0',
    draw => '½–½',
    blackWin => '0–1',
    whiteForfeit => 'X–F',
    blackForfeit => 'F–X',
    doubleForfeit => 'F–F',
    unfinished => 'Playing',
    disputed => 'Disputed',
    whiteHalf => '½–0',
    blackHalf => '0–½',
    bothLose => '0–0',
  };
}

class Player {
  Player({
    required this.id,
    required this.name,
    this.memberId = '',
    this.rating = 0,
    this.checkedIn = false,
    this.withdrawn = false,
    this.club = '',
    this.team = '',
    Set<String> avoid = const {},
    this.notes = '',
    this.registrationNote = '',
    this.noteHandled = '',
    this.source = '',
    Map<int, int> byes = const {},
    this.personId,
    this.house = false,
    this.state = '',
    this.reportName = '',
    Json ratingEvidence = const {},
    Json membershipEvidence = const {},
    this.pairingRating = 0,
    this.prizeRating = 0,
    this.ratingNote = '',
    this.foreignRating = 0,
    this.foreignFederation = '',
    this.fixedBoard = 0,
    this.reentryOf = '',
    Set<int> irrevocableByes = const {},
    this.computer = false,
    this.fideId = '',
    this.fideStandard = 0,
    this.fideRapid = 0,
    this.fideBlitz = 0,
    this.title = '',
    this.federation = '',
    this.birthDate = '',
    this.sex = '',
    Json fideEvidence = const {},
  }) : membershipEvidence = Map.unmodifiable(membershipEvidence),
       ratingEvidence = Map.unmodifiable(ratingEvidence),
       fideEvidence = Map.unmodifiable(fideEvidence),
       byes = Map.unmodifiable(byes),
       irrevocableByes = Set.unmodifiable(irrevocableByes),
       avoid = Set.unmodifiable(avoid);
  final String id, name, memberId, club, team, notes, source;

  /// Rule 28A TIP / 28F: a rating assigned for pairing only, or for prizes
  /// only. Zero means the published [rating] serves that purpose.
  final int pairingRating, prizeRating;

  /// Rule 28E: the stated cause for a TD-assigned rating.
  final String ratingNote;

  /// Rule 28C2 / 28D1: a disclosed foreign rating and its federation
  /// (`FIDE`, `CFC`, …) before conversion. Zero when none was disclosed.
  final int foreignRating;
  final String foreignFederation;

  /// Rule 20M3 / 35: a board this player always sits at. Zero means the
  /// board follows pairing order.
  final int fixedBoard;

  /// Rule 28S: the ID of this person's earlier entry in the same event,
  /// which this re-entry replaced. Empty for a first entry.
  final String reentryOf;

  /// Rule 22C4: rounds whose requested bye the player declared irrevocable.
  final Set<int> irrevocableByes;

  /// Rule 36: a computer entrant, never paired against another computer.
  final bool computer;

  /// FIDE identity for FIDE-rated sections (TRF record 001). Empty or zero
  /// when unknown. The ratings are FIDE's published standard, rapid and
  /// blitz ratings; see `fide.dart` for which one a section uses.
  final String fideId;
  final int fideStandard, fideRapid, fideBlitz;

  /// FIDE title code (`GM`, `IM`, `WGM`, `FM`, `WIM`, `CM`, `WFM`, `WCM`).
  final String title;

  /// FIDE three-letter federation (`USA`, `CAN`, …).
  final String federation;

  /// `YYYY` or `YYYY-MM-DD`; FIDE needs at least the year for new players.
  final String birthDate;

  /// `m` or `w`, as TRF writes it; empty when unknown.
  final String sex;

  /// Where the FIDE ratings came from: `source`, `list` (the rating list
  /// month, `YYYY-MM`) and `retrievedAt`.
  final Json fideEvidence;

  /// The rating the pairing engine ranks by (rule 28A TIP, 28F).
  int get effectivePairingRating => pairingRating > 0 ? pairingRating : rating;

  /// The rating prize eligibility uses (rule 28F).
  int get effectivePrizeRating => prizeRating > 0 ? prizeRating : rating;

  /// Rule 28L2: an unrated player has no published rating and no assigned
  /// pairing rating.
  bool get unrated => effectivePairingRating == 0;

  /// Free-form registration text from the roster source, separate from private notes.
  final String registrationNote;

  /// The [registrationNote] the director has dealt with (a bye given, a
  /// request declined). A note the website later changes differs from this
  /// and so asks to be read again.
  final String noteHandled;

  /// A registration note the director has not dealt with yet.
  bool get noteWaiting =>
      registrationNote.trim().isNotEmpty && noteHandled != registrationNote;

  /// Two-letter state for the rating report; empty when unknown.
  final String state;

  /// The name as US Chess should receive it (`LAST, FIRST`); empty to derive
  /// it from [name].
  final String reportName;
  final Json ratingEvidence;

  /// Membership observations are independent of pairing ratings.
  final Json membershipEvidence;
  final Set<String> avoid;
  final String? personId;
  final int rating;
  final bool checkedIn, withdrawn, house;
  final Map<int, int> byes;
  Player copy({
    String? name,
    String? memberId,
    int? rating,
    bool? checkedIn,
    bool? withdrawn,
    String? club,
    String? team,
    Set<String>? avoid,
    String? notes,
    String? registrationNote,
    String? noteHandled,
    Map<int, int>? byes,
    bool? house,
    String? state,
    String? reportName,
    Json? ratingEvidence,
    Json? membershipEvidence,
    int? pairingRating,
    int? prizeRating,
    String? ratingNote,
    int? foreignRating,
    String? foreignFederation,
    int? fixedBoard,
    String? reentryOf,
    Set<int>? irrevocableByes,
    bool? computer,
    String? fideId,
    int? fideStandard,
    int? fideRapid,
    int? fideBlitz,
    String? title,
    String? federation,
    String? birthDate,
    String? sex,
    Json? fideEvidence,
  }) => Player(
    id: id,
    personId: personId,
    name: name ?? this.name,
    memberId: memberId ?? this.memberId,
    rating: rating ?? this.rating,
    checkedIn: checkedIn ?? this.checkedIn,
    withdrawn: withdrawn ?? this.withdrawn,
    club: club ?? this.club,
    team: team ?? this.team,
    avoid: avoid ?? this.avoid,
    notes: notes ?? this.notes,
    registrationNote: registrationNote ?? this.registrationNote,
    noteHandled: noteHandled ?? this.noteHandled,
    source: source,
    byes: byes ?? this.byes,
    house: house ?? this.house,
    state: state ?? this.state,
    reportName: reportName ?? this.reportName,
    ratingEvidence: ratingEvidence ?? this.ratingEvidence,
    membershipEvidence: memberId != null && memberId != this.memberId
        ? const {}
        : membershipEvidence ?? this.membershipEvidence,
    pairingRating: pairingRating ?? this.pairingRating,
    prizeRating: prizeRating ?? this.prizeRating,
    ratingNote: ratingNote ?? this.ratingNote,
    foreignRating: foreignRating ?? this.foreignRating,
    foreignFederation: foreignFederation ?? this.foreignFederation,
    fixedBoard: fixedBoard ?? this.fixedBoard,
    reentryOf: reentryOf ?? this.reentryOf,
    irrevocableByes: irrevocableByes ?? this.irrevocableByes,
    computer: computer ?? this.computer,
    fideId: fideId ?? this.fideId,
    fideStandard: fideStandard ?? this.fideStandard,
    fideRapid: fideRapid ?? this.fideRapid,
    fideBlitz: fideBlitz ?? this.fideBlitz,
    title: title ?? this.title,
    federation: federation ?? this.federation,
    birthDate: birthDate ?? this.birthDate,
    sex: sex ?? this.sex,
    // A new FIDE ID invalidates evidence about the old one, unless the same
    // change brings evidence for the new one.
    fideEvidence:
        fideEvidence ??
        (fideId != null && fideId != this.fideId
            ? const {}
            : this.fideEvidence),
  );
  Json toJson() => {
    'id': id,
    'personId': personId ?? id,
    'name': name,
    'memberId': memberId,
    'rating': rating,
    'checkedIn': checkedIn,
    'withdrawn': withdrawn,
    'club': club,
    'team': team,
    'avoid': avoid.toList()..sort(),
    'notes': notes,
    'registrationNote': registrationNote,
    if (noteHandled.isNotEmpty) 'noteHandled': noteHandled,
    'source': source,
    'house': house,
    'byes': byes.map((k, v) => MapEntry('$k', v)),
    'state': state,
    'reportName': reportName,
    'ratingEvidence': ratingEvidence,
    'membershipEvidence': membershipEvidence,
    if (pairingRating != 0) 'pairingRating': pairingRating,
    if (prizeRating != 0) 'prizeRating': prizeRating,
    if (ratingNote.isNotEmpty) 'ratingNote': ratingNote,
    if (foreignRating != 0) 'foreignRating': foreignRating,
    if (foreignFederation.isNotEmpty) 'foreignFederation': foreignFederation,
    if (fixedBoard != 0) 'fixedBoard': fixedBoard,
    if (reentryOf.isNotEmpty) 'reentryOf': reentryOf,
    if (irrevocableByes.isNotEmpty)
      'irrevocableByes': irrevocableByes.toList()..sort(),
    if (computer) 'computer': computer,
    if (fideId.isNotEmpty) 'fideId': fideId,
    if (fideStandard != 0) 'fideStandard': fideStandard,
    if (fideRapid != 0) 'fideRapid': fideRapid,
    if (fideBlitz != 0) 'fideBlitz': fideBlitz,
    if (title.isNotEmpty) 'title': title,
    if (federation.isNotEmpty) 'federation': federation,
    if (birthDate.isNotEmpty) 'birthDate': birthDate,
    if (sex.isNotEmpty) 'sex': sex,
    if (fideEvidence.isNotEmpty) 'fideEvidence': fideEvidence,
  };
  factory Player.fromJson(Json j) => Player(
    id: j['id'] as String,
    personId: j['personId'] as String?,
    name: j['name'] as String,
    memberId: j['memberId'] as String,
    rating: j['rating'] as int,
    checkedIn: j['checkedIn'] as bool,
    withdrawn: j['withdrawn'] as bool,
    club: j['club'] as String,
    team: (j['team'] ?? '') as String,
    avoid: Set<String>.from(j['avoid'] as Iterable? ?? const []),
    notes: j['notes'] as String,
    registrationNote: (j['registrationNote'] ?? '') as String,
    noteHandled: (j['noteHandled'] ?? '') as String,
    source: j['source'] as String,
    house: (j['house'] ?? false) as bool,
    byes: (j['byes'] as Map).map(
      (k, v) => MapEntry(int.parse(k as String), v as int),
    ),
    state: (j['state'] ?? '') as String,
    reportName: (j['reportName'] ?? '') as String,
    ratingEvidence: Map<String, dynamic>.from(
      j['ratingEvidence'] as Map? ?? {},
    ),
    membershipEvidence: Map<String, dynamic>.from(
      (j['membershipEvidence'] ??
              (j['ratingEvidence'] is Map &&
                      (j['ratingEvidence'] as Map).containsKey('expiration')
                  ? j['ratingEvidence']
                  : const <Object?, Object?>{}))
          as Map,
    ),
    pairingRating: (j['pairingRating'] ?? 0) as int,
    prizeRating: (j['prizeRating'] ?? 0) as int,
    ratingNote: (j['ratingNote'] ?? '') as String,
    foreignRating: (j['foreignRating'] ?? 0) as int,
    foreignFederation: (j['foreignFederation'] ?? '') as String,
    fixedBoard: (j['fixedBoard'] ?? 0) as int,
    reentryOf: (j['reentryOf'] ?? '') as String,
    irrevocableByes: {
      for (final r in j['irrevocableByes'] as List? ?? const []) r as int,
    },
    computer: (j['computer'] ?? false) as bool,
    fideId: (j['fideId'] ?? '') as String,
    fideStandard: (j['fideStandard'] ?? 0) as int,
    fideRapid: (j['fideRapid'] ?? 0) as int,
    fideBlitz: (j['fideBlitz'] ?? 0) as int,
    title: (j['title'] ?? '') as String,
    federation: (j['federation'] ?? '') as String,
    birthDate: (j['birthDate'] ?? '') as String,
    sex: (j['sex'] ?? '') as String,
    fideEvidence: Map<String, dynamic>.from(
      j['fideEvidence'] as Map? ?? const {},
    ),
  );
}

class Game {
  const Game({
    required this.id,
    required this.white,
    required this.black,
    required this.board,
    this.leg = 1,
    this.outcome = Outcome.unreported,
    this.note = '',
    this.pairingAssumption,
    this.pairingReason = '',
    this.adjudicated = false,
    this.prizeOutcome,
    this.whitePartner = '',
    this.blackPartner = '',
    this.shortGame = false,
  });
  final String id, white, black, note;

  /// Bughouse: the second-board partner of each side. The game is one match
  /// result for the partnership; empty for ordinary chess.
  final String whitePartner, blackPartner;
  final int board, leg;
  final Outcome outcome;
  final Outcome? pairingAssumption;
  final String pairingReason;

  /// Rule 18G: the result was adjudicated by the director, not played out.
  final bool adjudicated;

  /// Rule 15I / 22C5 / 28M4: the result that counts for prizes when it
  /// differs from [outcome] (which is what the wall chart and the rating
  /// report carry). Null means prizes use [outcome].
  final Outcome? prizeOutcome;

  /// FIDE: the game lasted less than one move, so its result stands but
  /// FIDE does not rate it (TRF codes W, D, L). Only on a played result in
  /// a FIDE-rated section; US Chess still sees the result itself.
  final bool shortGame;
  Game copy({
    String? id,
    Outcome? outcome,
    String? white,
    String? black,
    int? board,
    String? note,
    Object? pairingAssumption = _unset,
    String? pairingReason,
    bool? adjudicated,
    Object? prizeOutcome = _unset,
    String? whitePartner,
    String? blackPartner,
    bool? shortGame,
  }) => Game(
    id: id ?? this.id,
    white: white ?? this.white,
    black: black ?? this.black,
    board: board ?? this.board,
    leg: leg,
    outcome: outcome ?? this.outcome,
    note: note ?? this.note,
    pairingAssumption: identical(pairingAssumption, _unset)
        ? this.pairingAssumption
        : pairingAssumption as Outcome?,
    pairingReason: pairingReason ?? this.pairingReason,
    adjudicated: adjudicated ?? this.adjudicated,
    prizeOutcome: identical(prizeOutcome, _unset)
        ? this.prizeOutcome
        : prizeOutcome as Outcome?,
    whitePartner: whitePartner ?? this.whitePartner,
    blackPartner: blackPartner ?? this.blackPartner,
    shortGame: shortGame ?? this.shortGame,
  );
  Json toJson() => {
    'id': id,
    'white': white,
    'black': black,
    'board': board,
    'leg': leg,
    'outcome': outcome.name,
    'note': note,
    'pairingAssumption': pairingAssumption?.name,
    'pairingReason': pairingReason,
    if (adjudicated) 'adjudicated': adjudicated,
    if (prizeOutcome != null) 'prizeOutcome': prizeOutcome!.name,
    if (whitePartner.isNotEmpty) 'whitePartner': whitePartner,
    if (blackPartner.isNotEmpty) 'blackPartner': blackPartner,
    if (shortGame) 'shortGame': shortGame,
  };
  factory Game.fromJson(Json j) => Game(
    id: j['id'] as String,
    white: j['white'] as String,
    black: j['black'] as String,
    board: j['board'] as int,
    leg: j['leg'] as int,
    outcome: Outcome.values.byName(j['outcome'] as String),
    note: j['note'] as String,
    pairingAssumption: j['pairingAssumption'] == null
        ? null
        : Outcome.values.byName(j['pairingAssumption'] as String),
    pairingReason: (j['pairingReason'] ?? '') as String,
    adjudicated: (j['adjudicated'] ?? false) as bool,
    prizeOutcome: j['prizeOutcome'] == null
        ? null
        : Outcome.values.byName(j['prizeOutcome'] as String),
    whitePartner: (j['whitePartner'] ?? '') as String,
    blackPartner: (j['blackPartner'] ?? '') as String,
    shortGame: (j['shortGame'] ?? false) as bool,
  );
}

class ByeAward {
  const ByeAward(
    this.player,
    this.points,
    this.reason, {
    this.allocated = false,
  });
  final String player, reason;
  final int points;
  final bool allocated;
  Json toJson() => {
    'player': player,
    'points': points,
    'reason': reason,
    'allocated': allocated,
  };
  factory ByeAward.fromJson(Json j) => ByeAward(
    j['player'] as String,
    j['points'] as int,
    j['reason'] as String,
    allocated: j['allocated'] as bool,
  );
}

class Round {
  Round({
    required this.number,
    required List<Game> games,
    List<ByeAward> byes = const [],
    this.postedAt,
    this.startedAt,
    this.revision = 1,
    this.policy = 'quad-30G-v1',
    this.note = '',
    List<String> explanations = const [],
  }) : games = List.unmodifiable(games),
       explanations = List.unmodifiable(explanations),
       byes = List.unmodifiable(byes);
  final int number, revision;
  final List<Game> games;
  final List<ByeAward> byes;
  final String? postedAt, startedAt;
  final String policy, note;

  /// Rule 29E TIP: why each pairing decision was made (transpositions,
  /// interchanges, drop-downs, the bye), for the director's review.
  final List<String> explanations;
  bool get complete => games.every((g) => g.outcome.resolved);
  bool get hasPlay =>
      startedAt != null || games.any((g) => g.outcome != Outcome.unreported);

  /// The boards that have not started: no result and no pairing assumption
  /// on any of their games (both games of a double-game board count
  /// together), in board order.
  List<int> get unstartedBoards {
    final started = {
      for (final g in games)
        if (g.outcome != Outcome.unreported || g.pairingAssumption != null)
          g.board,
    };
    return {
      for (final g in games)
        if (!started.contains(g.board)) g.board,
    }.toList()..sort();
  }

  Round copy({
    List<Game>? games,
    List<ByeAward>? byes,
    String? postedAt,
    String? startedAt,
    int? revision,
    String? note,
    List<String>? explanations,
  }) => Round(
    number: number,
    games: games ?? this.games,
    byes: byes ?? this.byes,
    postedAt: postedAt ?? this.postedAt,
    startedAt: startedAt ?? this.startedAt,
    revision: revision ?? this.revision,
    policy: policy,
    note: note ?? this.note,
    explanations: explanations ?? this.explanations,
  );
  Json toJson() => {
    'number': number,
    'games': games.map((g) => g.toJson()).toList(),
    'byes': byes.map((b) => b.toJson()).toList(),
    'postedAt': postedAt,
    'startedAt': startedAt,
    'revision': revision,
    'policy': policy,
    'note': note,
    if (explanations.isNotEmpty) 'explanations': explanations,
  };
  factory Round.fromJson(Json j) => Round(
    number: j['number'] as int,
    games: (j['games'] as List).map((g) => Game.fromJson(g as Json)).toList(),
    byes: (j['byes'] as List).map((b) => ByeAward.fromJson(b as Json)).toList(),
    postedAt: j['postedAt'] as String?,
    startedAt: j['startedAt'] as String?,
    revision: j['revision'] as int,
    policy: j['policy'] as String,
    note: j['note'] as String,
    explanations: List<String>.from(j['explanations'] as Iterable? ?? const []),
  );
}

class Section {
  Section({
    required this.id,
    required this.name,
    required List<String> players,
    this.format = Format.swiss,
    this.plannedRounds = 3,
    this.boardStart = 1,
    this.doubleGames = false,
    List<Round> rounds = const [],
    this.ratingCeiling = 0,
    this.ratingFloor = 0,
    Map<String, String> rangeExceptions = const {},
    this.timeControl = '',
    this.sideGames = false,
    List<List<int>> quadPairings = const [],
    this.accelerated = Acceleration.none,
    this.avoidTeammates = false,
    Set<Variation> variations = const {},
    this.byeRules = const ByePolicy(),
    PrizeTable? prizes,
    this.rrTable = '',
    this.doubleCycle = false,
    this.homeTeam = '',
    this.holland = const Holland(),
    this.bracket = const Bracket(),
    List<List<String>> partners = const [],
    this.unrated = false,
    this.fideRated = false,
    this.fideRanking = '',
    List<String> fideOrder = const [],
    this.pabPoints = 2,
    this.bakuLast = '',
    this.roundsUnset = false,
    this.startDate = '',
    this.endDate = '',
  }) : fideOrder = List.unmodifiable(fideOrder),
       rangeExceptions = Map.unmodifiable(rangeExceptions),
       players = List.unmodifiable(players),
       partners = List.unmodifiable(
         partners.map((p) => List<String>.unmodifiable(p)),
       ),
       quadPairings = List.unmodifiable(
         quadPairings.map((r) => List<int>.unmodifiable(r)),
       ),
       variations = Set.unmodifiable(variations),
       prizes = prizes ?? PrizeTable.none,
       rounds = List.unmodifiable(rounds);
  final String id, name;

  /// Rule 28R: accelerated pairings. A FIDE-rated Swiss may use only
  /// [Acceleration.baku] (C.04.7 1). Announced before round 1.
  final Acceleration accelerated;

  /// Rule 28N: avoid pairing team-mates using the plus-two method.
  final bool avoidTeammates;

  /// Announced pairing variations, stored by rule number.
  final Set<Variation> variations;

  /// Rule 22C: announced half-point bye availability.
  final ByePolicy byeRules;

  /// Rules 32–33: the announced prize table and payout terms. See
  /// `prizes.dart` for the schema.
  final PrizeTable prizes;

  /// Rule 30A: the round-robin table. Empty keeps the circle method
  /// (`circle-rr-v1`); `crenshaw` uses the Crenshaw-Berger tables.
  final String rrTable;

  /// Rule 30F: a double round robin played as a second cycle with colors
  /// reversed, instead of both games in the same round.
  final bool doubleCycle;

  /// Scheveningen: the team label of side A; every other player is side B.
  final String homeTeam;

  /// Rule 30H / 30I: the section's place in a Holland system.
  final Holland holland;

  /// The knockout bracket: match rules, seeds and the rounds as played.
  final Bracket bracket;

  /// Bughouse partnerships: two player IDs each.
  final List<List<String>> partners;

  /// Left out of the rating report (bughouse, ladders, unrated events).
  final bool unrated;

  /// Rated by FIDE: FIDE registers each section as its own tournament.
  /// With [unrated] false the section is dual rated (US Chess and FIDE);
  /// with [unrated] true it is FIDE only. A FIDE-rated Swiss is paired with
  /// the FIDE Dutch system.
  final bool fideRated;

  /// TRF record 172: how players are ranked for pairing numbers. Empty uses
  /// the default for the section (see `fideRankingMethod`).
  final String fideRanking;

  /// C.04.2: the FIDE pairing numbers fixed when round 1 was posted, as
  /// player IDs in order. Later rating or name edits do not renumber the
  /// section; late entries are slotted in by rating. Ignored while the
  /// section has no rounds.
  final List<String> fideOrder;

  /// C.04.1 3: the half-points a pairing-allocated bye scores in a
  /// FIDE-rated Swiss: 2 (a win, the default), 1 (a draw) or 0. The same
  /// for every bye of the section, so it is fixed once one is given.
  final int pabPoints;

  /// C.04.7 1.3.2: with the Baku acceleration, the last player of group A,
  /// fixed when round 1 is paired so late entries do not move the group's
  /// boundary. Empty before round 1.
  final String bakuLast;

  /// The section's own first and last day, for one of several schedules of
  /// a longer event. Empty is the event's ([firstDay], [lastDay]).
  final String startDate, endDate;
  String firstDay(Event event) => startDate.isEmpty ? event.date : startDate;
  String lastDay(Event event) => endDate.isEmpty ? event.lastDate : endDate;

  /// Empty inherits the event default. Ladders may use different controls.
  final String timeControl;
  final bool sideGames;
  String effectiveTimeControl(Event event) =>
      timeControl.isEmpty ? event.timeControl : timeControl;
  final List<String> players;
  final Format format;
  final int plannedRounds, boardStart;

  /// A registration list named this section but not its number of rounds,
  /// and the director has not said yet. [plannedRounds] is only a stand-in
  /// until then, and the section is not paired.
  final bool roundsUnset;

  /// Rule 28H: the announced rating range. Entrants rated at or above
  /// [ratingCeiling] or below [ratingFloor] do not belong; zero is no
  /// limit. Unrated players are below any floor and under any ceiling.
  final int ratingCeiling, ratingFloor;

  /// Players the director allowed in despite the rating range (K03), by ID,
  /// with the reason they recorded.
  final Map<String, String> rangeExceptions;
  final bool doubleGames;
  final List<Round> rounds;

  /// Results may arrive out of order, or an earlier result may be reopened.
  /// Every unresolved persisted round still reserves its players and boards.
  Iterable<Round> get unresolvedRounds => rounds.where((r) => !r.complete);

  /// Three rounds of White/Black roster slots, independent of player identity.
  /// Empty uses the standard quad schedule.
  final List<List<int>> quadPairings;

  /// A ladder has no planned round count: it is finished whenever every
  /// recorded challenge game has a result.
  bool get finished => format == Format.ladder
      ? rounds.isNotEmpty && rounds.every((r) => r.complete)
      : rounds.length >= plannedRounds && rounds.every((r) => r.complete);
  Section copy({
    String? name,
    List<String>? players,
    Format? format,
    int? plannedRounds,
    int? boardStart,
    bool? doubleGames,
    List<Round>? rounds,
    int? ratingCeiling,
    int? ratingFloor,
    Map<String, String>? rangeExceptions,
    String? timeControl,
    bool? sideGames,
    List<List<int>>? quadPairings,
    Acceleration? accelerated,
    bool? avoidTeammates,
    Set<Variation>? variations,
    ByePolicy? byeRules,
    PrizeTable? prizes,
    String? rrTable,
    bool? doubleCycle,
    String? homeTeam,
    Holland? holland,
    Bracket? bracket,
    List<List<String>>? partners,
    bool? unrated,
    bool? fideRated,
    String? fideRanking,
    List<String>? fideOrder,
    int? pabPoints,
    String? bakuLast,
    bool? roundsUnset,
    String? startDate,
    String? endDate,
  }) => Section(
    id: id,
    name: name ?? this.name,
    players: players ?? this.players,
    format: format ?? this.format,
    plannedRounds: plannedRounds ?? this.plannedRounds,
    boardStart: boardStart ?? this.boardStart,
    doubleGames: doubleGames ?? this.doubleGames,
    rounds: rounds ?? this.rounds,
    ratingCeiling: ratingCeiling ?? this.ratingCeiling,
    ratingFloor: ratingFloor ?? this.ratingFloor,
    rangeExceptions: rangeExceptions ?? this.rangeExceptions,
    timeControl: timeControl ?? this.timeControl,
    sideGames: sideGames ?? this.sideGames,
    quadPairings: quadPairings ?? this.quadPairings,
    accelerated: accelerated ?? this.accelerated,
    avoidTeammates: avoidTeammates ?? this.avoidTeammates,
    variations: variations ?? this.variations,
    byeRules: byeRules ?? this.byeRules,
    prizes: prizes ?? this.prizes,
    rrTable: rrTable ?? this.rrTable,
    doubleCycle: doubleCycle ?? this.doubleCycle,
    homeTeam: homeTeam ?? this.homeTeam,
    holland: holland ?? this.holland,
    bracket: bracket ?? this.bracket,
    partners: partners ?? this.partners,
    unrated: unrated ?? this.unrated,
    fideRated: fideRated ?? this.fideRated,
    fideRanking: fideRanking ?? this.fideRanking,
    fideOrder: fideOrder ?? this.fideOrder,
    pabPoints: pabPoints ?? this.pabPoints,
    bakuLast: bakuLast ?? this.bakuLast,
    roundsUnset: roundsUnset ?? this.roundsUnset,
    startDate: startDate ?? this.startDate,
    endDate: endDate ?? this.endDate,
  );
  Json toJson() => {
    'id': id,
    'name': name,
    'players': players,
    'format': format.name,
    'plannedRounds': plannedRounds,
    'boardStart': boardStart,
    'doubleGames': doubleGames,
    'rounds': rounds.map((r) => r.toJson()).toList(),
    'ratingCeiling': ratingCeiling,
    if (ratingFloor > 0) 'ratingFloor': ratingFloor,
    if (rangeExceptions.isNotEmpty) 'rangeExceptions': rangeExceptions,
    'timeControl': timeControl,
    'sideGames': sideGames,
    if (quadPairings.isNotEmpty) 'quadPairings': quadPairings,
    if (accelerated != Acceleration.none) 'accelerated': accelerated.code,
    if (avoidTeammates) 'avoidTeammates': avoidTeammates,
    if (variations.isNotEmpty) 'variations': Variation.codes(variations),
    if (byeRules.toJson().isNotEmpty) 'byeRules': byeRules.toJson(),
    if (prizes.toJson().isNotEmpty) 'prizes': prizes.toJson(),
    if (rrTable.isNotEmpty) 'rrTable': rrTable,
    if (doubleCycle) 'doubleCycle': doubleCycle,
    if (homeTeam.isNotEmpty) 'homeTeam': homeTeam,
    if (holland.toJson().isNotEmpty) 'holland': holland.toJson(),
    if (bracket.toJson().isNotEmpty) 'bracket': bracket.toJson(),
    if (partners.isNotEmpty) 'partners': partners,
    if (unrated) 'unrated': unrated,
    if (fideRated) 'fideRated': fideRated,
    if (fideRanking.isNotEmpty) 'fideRanking': fideRanking,
    if (fideOrder.isNotEmpty) 'fideOrder': fideOrder,
    if (pabPoints != 2) 'pabPoints': pabPoints,
    if (bakuLast.isNotEmpty) 'bakuLast': bakuLast,
    if (roundsUnset) 'roundsUnset': roundsUnset,
    if (startDate.isNotEmpty) 'startDate': startDate,
    if (endDate.isNotEmpty) 'endDate': endDate,
  };
  factory Section.fromJson(Json j) => Section(
    id: j['id'] as String,
    name: j['name'] as String,
    players: List<String>.from(j['players'] as Iterable),
    format: Format.values.byName(j['format'] as String),
    plannedRounds: j['plannedRounds'] as int,
    boardStart: j['boardStart'] as int,
    doubleGames: j['doubleGames'] as bool,
    rounds: (j['rounds'] as List)
        .map((r) => Round.fromJson(r as Json))
        .toList(),
    ratingCeiling: (j['ratingCeiling'] ?? 0) as int,
    ratingFloor: (j['ratingFloor'] ?? 0) as int,
    rangeExceptions: Map<String, String>.from(
      j['rangeExceptions'] as Map? ?? const {},
    ),
    timeControl: (j['timeControl'] ?? '') as String,
    sideGames: (j['sideGames'] ?? false) as bool,
    quadPairings: [
      for (final r in j['quadPairings'] as List? ?? const [])
        List<int>.from(r as Iterable),
    ],
    accelerated: Acceleration.parse((j['accelerated'] ?? '') as String),
    avoidTeammates: (j['avoidTeammates'] ?? false) as bool,
    variations: {
      for (final code in j['variations'] as Iterable? ?? const [])
        Variation.parse(code as String),
    },
    byeRules: ByePolicy.fromJson(
      Map<String, dynamic>.from(j['byeRules'] as Map? ?? const {}),
    ),
    prizes: PrizeTable.fromJson(
      Map<String, dynamic>.from(j['prizes'] as Map? ?? const {}),
    ),
    rrTable: (j['rrTable'] ?? '') as String,
    doubleCycle: (j['doubleCycle'] ?? false) as bool,
    homeTeam: (j['homeTeam'] ?? '') as String,
    holland: Holland.fromJson(
      Map<String, dynamic>.from(j['holland'] as Map? ?? const {}),
    ),
    bracket: Bracket.fromJson(
      Map<String, dynamic>.from(j['bracket'] as Map? ?? const {}),
    ),
    partners: [
      for (final p in j['partners'] as List? ?? const [])
        List<String>.from(p as Iterable),
    ],
    unrated: (j['unrated'] ?? false) as bool,
    fideRated: (j['fideRated'] ?? false) as bool,
    fideRanking: (j['fideRanking'] ?? '') as String,
    fideOrder: List<String>.from(j['fideOrder'] as Iterable? ?? const []),
    pabPoints: (j['pabPoints'] ?? 2) as int,
    bakuLast: (j['bakuLast'] ?? '') as String,
    roundsUnset: (j['roundsUnset'] ?? false) as bool,
    startDate: (j['startDate'] ?? '') as String,
    endDate: (j['endDate'] ?? '') as String,
  );
}

/// A FIDE official: an arbiter's name and FIDE ID.
class FideOfficial {
  const FideOfficial({this.name = '', this.id = ''});
  final String name;
  final String id;

  bool get isEmpty => name.isEmpty && id.isEmpty;
  Json toJson() => {'name': name, 'id': id};

  @override
  bool operator ==(Object other) =>
      other is FideOfficial && other.name == name && other.id == id;
  @override
  int get hashCode => Object.hash(name, id);
}

/// FIDE registration details shared by the event's FIDE-rated sections
/// (TRF records 032, 102 and 112). Stored under `Event.fide` as
/// `federation`, `chiefArbiter`, `chiefArbiterId` and `deputies` (a list
/// of `{name, id}`).
class FideRegistration {
  const FideRegistration({
    this.federation = '',
    this.chiefArbiter = const FideOfficial(),
    this.deputies = const [],
  });

  /// Three capital letters; blank reports as [defaultFederation].
  final String federation;
  final FideOfficial chiefArbiter;
  final List<FideOfficial> deputies;

  static const defaultFederation = 'USA';

  /// The federation TRF record 032 reports.
  String get reportFederation =>
      federation.trim().isEmpty ? defaultFederation : federation.trim();

  bool get isEmpty =>
      federation.isEmpty && chiefArbiter.isEmpty && deputies.isEmpty;

  /// Every official with a role label: the chief arbiter, then deputies.
  List<(String, FideOfficial)> get officials => [
    if (!chiefArbiter.isEmpty) ('Chief arbiter', chiefArbiter),
    for (final d in deputies) ('Deputy ${d.name}'.trim(), d),
  ];

  FideRegistration copy({
    String? federation,
    FideOfficial? chiefArbiter,
    List<FideOfficial>? deputies,
  }) => FideRegistration(
    federation: federation ?? this.federation,
    chiefArbiter: chiefArbiter ?? this.chiefArbiter,
    deputies: deputies ?? this.deputies,
  );

  Json toJson() => {
    if (federation.isNotEmpty) 'federation': federation,
    if (chiefArbiter.name.isNotEmpty) 'chiefArbiter': chiefArbiter.name,
    if (chiefArbiter.id.isNotEmpty) 'chiefArbiterId': chiefArbiter.id,
    if (deputies.isNotEmpty) 'deputies': [for (final d in deputies) d.toJson()],
  };

  /// Reads the stored object. Malformed values (automation, a hand-edited
  /// file) are refused with a message rather than a type error.
  factory FideRegistration.fromJson(Object? j) {
    if (j == null) return const FideRegistration();
    if (j is! Map) {
      throw const TournamentException(
        'FIDE registration is an object with the officials and federation.',
      );
    }
    String text(Object? value) => switch (value) {
      null => '',
      final String s => s,
      final num n => '$n',
      _ => throw const TournamentException(
        'FIDE officials and the federation are text.',
      ),
    };
    final deputies = j['deputies'] ?? const <Object?>[];
    if (deputies is! List || deputies.any((d) => d is! Map)) {
      throw const TournamentException(
        'Deputy arbiters are a list of names and FIDE IDs.',
      );
    }
    return FideRegistration(
      federation: text(j['federation']),
      chiefArbiter: FideOfficial(
        name: text(j['chiefArbiter']),
        id: text(j['chiefArbiterId']),
      ),
      deputies: List.unmodifiable([
        for (final d in deputies.cast<Map<dynamic, dynamic>>())
          FideOfficial(name: text(d['name']), id: text(d['id'])),
      ]),
    );
  }
}

class Event {
  Event({
    required this.id,
    required this.name,
    required this.date,
    this.revision = 0,
    this.timeControl = 'G/65 d10',
    this.venue = '',
    this.tdId = '',
    this.assistantTdId = '',
    this.otherTdIds = '',
    this.affiliateId = '',
    this.practice = false,
    this.backupFolder = '',
    this.lastBackupRevision,
    List<Player> players = const [],
    List<Section> sections = const [],
    List<Json> transitions = const [],
    this.notes = '',
    this.submission = '',
    Json rosterSource = const {},
    this.endDate = '',
    this.city = '',
    this.state = '',
    this.zip = '',
    this.level = 'N',
    this.useTiebreaks = false,
    this.policy =
        'Requested byes: ½ point before the round is posted. Equal scores share a place unless tie-break rankings are enabled.',
    this.colorToss = ColorToss.none,
    List<String> tiebreaks = const [],
    this.online = false,
    List<Json> rulings = const [],
    this.fide = const FideRegistration(),
    List<String> fideTiebreaks = const [],
    this.playUpLimit = 0,
  }) : rosterSource = Map.unmodifiable(rosterSource),
       fideTiebreaks = List.unmodifiable(fideTiebreaks),
       players = List.unmodifiable(players),
       sections = List.unmodifiable(sections),
       tiebreaks = List.unmodifiable(tiebreaks),
       rulings = List.unmodifiable(
         rulings.map((r) => Map<String, dynamic>.unmodifiable(r)),
       ),
       transitions = List.unmodifiable(
         transitions.map((t) => Map<String, dynamic>.unmodifiable(t)),
       );

  /// Rule 29E2 / 28J: the round-1 coin toss, shared by every section;
  /// [ColorToss.none] before round 1.
  final ColorToss colorToss;

  /// Rule 34B: the announced tie-break order, by method code (see
  /// `tiebreaks.dart`). Empty means the US Chess default order.
  final List<String> tiebreaks;

  /// Chapter 10: an online event, reported with online rating categories.
  final bool online;

  /// The announced play-up rule: a player may enter the section above
  /// their own when rated within this many points of the lower section's
  /// rating cap. Zero is no rule. See `playUpProblem`.
  final int playUpLimit;

  /// FIDE registration details shared by the event's FIDE-rated sections.
  final FideRegistration fide;

  /// C.07: the announced FIDE tie-break order for FIDE-rated sections, by
  /// TRF code (`BH:C1`, `BH`, `SB`, …). Empty uses the C.07 recommendation.
  final List<String> fideTiebreaks;

  /// Rules 13I, 20K, 21H–L, 18G: the ruling, penalty and appeal log.
  /// Each entry has `id`, `at`, `kind`, `round`, `section`, `players`,
  /// `text`, `decidedBy` and `outcome`.
  final List<Json> rulings;
  final String id,
      name,
      date,
      timeControl,
      venue,
      tdId,
      affiliateId,
      backupFolder,
      notes,
      submission,
      policy;

  /// Last day of a multi-day event; empty for a one-day event.
  final String endDate;

  /// Assistant chief TD's US Chess ID (`H_ATD_ID`/`S_ATD_ID`) and the other
  /// TDs who worked the event, comma separated (`H_OTHER_TD`). US Chess
  /// credits them as event officials from the report.
  final String assistantTdId, otherTdIds;

  /// Rating report location and 2C section type (`S_SCH_LVL`).
  final String city, state, zip, level;
  String get lastDate => endDate.isEmpty ? date : endDate;
  final int revision;
  final int? lastBackupRevision;
  final bool practice;
  final bool useTiebreaks;
  final Json rosterSource;
  final List<Player> players;
  final List<Section> sections;
  final List<Json> transitions;
  Player player(String id) => players.firstWhere(
    (p) => p.id == id,
    orElse: () => throw TournamentException('No player has the ID "$id".'),
  );
  Section? sectionOf(String id) =>
      sections.where((s) => s.players.contains(id)).firstOrNull;
  Set<String> get withdrawnIds => {
    for (final p in players)
      if (p.withdrawn) p.id,
  };
  Iterable<Game> get games =>
      sections.expand((s) => s.rounds).expand((r) => r.games);
  Event copy({
    String? name,
    String? date,
    String? timeControl,
    String? venue,
    String? tdId,
    String? assistantTdId,
    String? otherTdIds,
    String? affiliateId,
    int? revision,
    bool? practice,
    String? backupFolder,
    Object? lastBackupRevision = _unset,
    List<Player>? players,
    List<Section>? sections,
    List<Json>? transitions,
    String? notes,
    String? submission,
    Json? rosterSource,
    String? policy,
    String? endDate,
    String? city,
    String? state,
    String? zip,
    String? level,
    bool? useTiebreaks,
    ColorToss? colorToss,
    List<String>? tiebreaks,
    bool? online,
    List<Json>? rulings,
    FideRegistration? fide,
    List<String>? fideTiebreaks,
    int? playUpLimit,
  }) => Event(
    id: id,
    name: name ?? this.name,
    date: date ?? this.date,
    timeControl: timeControl ?? this.timeControl,
    venue: venue ?? this.venue,
    tdId: tdId ?? this.tdId,
    assistantTdId: assistantTdId ?? this.assistantTdId,
    otherTdIds: otherTdIds ?? this.otherTdIds,
    affiliateId: affiliateId ?? this.affiliateId,
    revision: revision ?? this.revision,
    practice: practice ?? this.practice,
    backupFolder: backupFolder ?? this.backupFolder,
    lastBackupRevision: identical(lastBackupRevision, _unset)
        ? this.lastBackupRevision
        : lastBackupRevision as int?,
    players: players ?? this.players,
    sections: sections ?? this.sections,
    transitions: transitions ?? this.transitions,
    notes: notes ?? this.notes,
    submission: submission ?? this.submission,
    rosterSource: rosterSource ?? this.rosterSource,
    policy: policy ?? this.policy,
    endDate: endDate ?? this.endDate,
    city: city ?? this.city,
    state: state ?? this.state,
    zip: zip ?? this.zip,
    level: level ?? this.level,
    useTiebreaks: useTiebreaks ?? this.useTiebreaks,
    colorToss: colorToss ?? this.colorToss,
    tiebreaks: tiebreaks ?? this.tiebreaks,
    online: online ?? this.online,
    rulings: rulings ?? this.rulings,
    fide: fide ?? this.fide,
    fideTiebreaks: fideTiebreaks ?? this.fideTiebreaks,
    playUpLimit: playUpLimit ?? this.playUpLimit,
  );
  Json toJson() => {
    'id': id,
    'name': name,
    'date': date,
    'timeControl': timeControl,
    'venue': venue,
    'tdId': tdId,
    'assistantTdId': assistantTdId,
    'otherTdIds': otherTdIds,
    'affiliateId': affiliateId,
    'revision': revision,
    'practice': practice,
    'backupFolder': backupFolder,
    'lastBackupRevision': lastBackupRevision,
    'players': players.map((p) => p.toJson()).toList(),
    'sections': sections.map((s) => s.toJson()).toList(),
    'transitions': transitions,
    'notes': notes,
    'submission': submission,
    'rosterSource': rosterSource,
    'policy': policy,
    'endDate': endDate,
    'city': city,
    'state': state,
    'zip': zip,
    'level': level,
    'useTiebreaks': useTiebreaks,
    if (colorToss != ColorToss.none) 'colorToss': colorToss.code,
    if (tiebreaks.isNotEmpty) 'tiebreaks': tiebreaks,
    if (online) 'online': online,
    if (rulings.isNotEmpty) 'rulings': rulings,
    if (!fide.isEmpty) 'fide': fide.toJson(),
    if (fideTiebreaks.isNotEmpty) 'fideTiebreaks': fideTiebreaks,
    if (playUpLimit > 0) 'playUpLimit': playUpLimit,
  };
  factory Event.fromJson(Json j) => Event(
    id: j['id'] as String,
    name: j['name'] as String,
    date: j['date'] as String,
    useTiebreaks: (j['useTiebreaks'] ?? false) as bool,
    timeControl: j['timeControl'] as String,
    venue: j['venue'] as String,
    tdId: j['tdId'] as String,
    assistantTdId: (j['assistantTdId'] ?? '') as String,
    otherTdIds: (j['otherTdIds'] ?? '') as String,
    affiliateId: j['affiliateId'] as String,
    revision: j['revision'] as int,
    practice: j['practice'] as bool,
    backupFolder: j['backupFolder'] as String,
    lastBackupRevision: j['lastBackupRevision'] as int?,
    players: (j['players'] as List)
        .map((p) => Player.fromJson(p as Json))
        .toList(),
    sections: (j['sections'] as List)
        .map((s) => Section.fromJson(s as Json))
        .toList(),
    transitions: List<Json>.from(j['transitions'] as Iterable),
    notes: (j['notes'] ?? '') as String,
    submission: (j['submission'] ?? '') as String,
    rosterSource: Map<String, dynamic>.from(j['rosterSource'] as Map? ?? {}),
    policy: (j['policy'] ?? '') as String,
    endDate: (j['endDate'] ?? '') as String,
    city: (j['city'] ?? '') as String,
    state: (j['state'] ?? '') as String,
    zip: (j['zip'] ?? '') as String,
    level: (j['level'] ?? 'N') as String,
    colorToss: ColorToss.parse((j['colorToss'] ?? '') as String),
    tiebreaks: List<String>.from(j['tiebreaks'] as Iterable? ?? const []),
    online: (j['online'] ?? false) as bool,
    rulings: List<Json>.from(
      (j['rulings'] as List? ?? const []).map(
        (r) => Map<String, dynamic>.from(r as Map),
      ),
    ),
    fide: FideRegistration.fromJson(j['fide']),
    fideTiebreaks: List<String>.from(
      j['fideTiebreaks'] as Iterable? ?? const [],
    ),
    playUpLimit: (j['playUpLimit'] ?? 0) as int,
  );
  String encode() => jsonEncode(toJson());
  factory Event.decode(String source) =>
      Event.fromJson(jsonDecode(source) as Json);
}

/// The fields of an event's JSON that belong to the computer it is open on,
/// not to the tournament: its save counter and where its backups go. A
/// change to these alone is not a step in the tournament's history. Add a
/// new per-computer field here and every comparison follows.
const computerEventFields = {'revision', 'backupFolder', 'lastBackupRevision'};

/// The tournament in [event] without [computerEventFields]: equal for two
/// events that differ only in those.
String tournamentContent(Event event) => jsonEncode(
  event.toJson()..removeWhere((key, _) => computerEventFields.contains(key)),
);

/// Why [playerId] can no longer be removed from the event, or null while
/// they can. Removal is only for entries that never took part: once their
/// section is paired, or a round anywhere names them, they withdraw instead.
/// Unpairing the section makes them removable again.
String? removeBlocker(Event e, String playerId) {
  final p = e.player(playerId), s = e.sectionOf(playerId);
  if (s != null && s.rounds.isNotEmpty) {
    return '${s.name} has been paired. Withdraw ${p.name} instead, or, for an '
        'entry made twice, choose Duplicate of under Pairing requests on '
        'their card.';
  }
  final named = e.sections
      .expand((s) => s.rounds)
      .any(
        (r) =>
            r.byes.any((b) => b.player == playerId) ||
            r.games.any((g) => g.white == playerId || g.black == playerId),
      );
  final transferred = e.transitions.any(
    (t) =>
        (t['effectiveRound'] as int) > 1 &&
        (t['players'] as List).contains(playerId),
  );
  if (named || transferred) {
    return '${p.name} has played in this event. Withdraw them instead.';
  }
  return null;
}

/// Starts the note on an entry set aside as a second one for somebody.
const duplicateNote = 'Duplicate entry for';

/// Why [playerId] cannot be set aside as a second entry for somebody already
/// here, or null when it can: nobody ever sat down to play as them.
String? duplicateBlocker(Event e, String playerId) {
  final p = e.player(playerId);
  for (final s in e.sections) {
    for (final r in s.rounds) {
      for (final g in r.games) {
        if (g.white != playerId && g.black != playerId) continue;
        if (g.outcome.played) {
          return '${p.name} played in round ${r.number} of ${s.name}, so this '
              'entry is not a spare one. Correct that game first.';
        }
        if (!g.outcome.resolved) {
          return '${p.name} is on board ${g.board} in round ${r.number} of '
              '${s.name}. Record the forfeit, or re-pair the boards not '
              'started, first.';
        }
      }
    }
  }
  return null;
}

/// Rule 28S: the entry [player]'s chain of re-entries started from. A
/// re-entry is the same person as the entry it replaced, so it may carry the
/// same US Chess ID; an entry that re-enters nobody is its own root.
Player reentryRoot(Event event, Player player) {
  final byId = {for (final p in event.players) p.id: p};
  final seen = {player.id};
  var root = player;
  while (root.reentryOf.isNotEmpty &&
      seen.add(root.reentryOf) &&
      byId[root.reentryOf] != null) {
    root = byId[root.reentryOf]!;
  }
  return root;
}

/// Whether [a] and [b] are entries of one person linked by re-entry.
bool sameReentryChain(Event event, Player a, Player b) =>
    a.id != b.id && reentryRoot(event, a).id == reentryRoot(event, b).id;

/// How many boards [s] needs: one for each game its players can make, so an
/// odd player, who has a bye, takes none. Players in [out] have withdrawn
/// and need none either. A single player holds the section's one place.
int boardsNeeded(Section s, {Set<String> out = const {}}) {
  final playing = s.players.where((id) => !out.contains(id)).length;
  return playing < 2 ? playing : playing ~/ 2;
}

/// How many boards [s] is given when boards are laid out: one more than it
/// needs while its number is odd, so the next player in moves nothing.
int boardsWithRoom(Section s, {Set<String> out = const {}}) =>
    (s.players.where((id) => !out.contains(id)).length + 1) ~/ 2;

/// The first board after every board [sections] have room on or are using.
int nextBoard(Iterable<Section> sections) => [
  1,
  for (final s in sections) s.boardStart + boardsWithRoom(s),
  for (final b in _liveBoards(sections)) b + 1,
].reduce(max);

/// The boards of [sections] with a game still to finish. A round posted
/// keeps its boards even once its section has moved to others.
Set<int> _liveBoards(Iterable<Section> sections) => {
  for (final s in sections)
    for (final r in s.unresolvedRounds)
      for (final g in r.games) g.board,
};

/// Board ranges stay where the TD put them. A section in [changed] that has
/// grown pushes the sections after it down: those nobody has been paired in
/// to give it room ([boardsWithRoom]), the others only when the games it
/// needs ([boardsNeeded]) run into theirs. While a round is being played a
/// section that has been paired is not pushed: the grown one moves after
/// all the others instead ([nextBoard]), again only for games it needs.
/// Players in [out] have withdrawn and need no board. [before] is every
/// section as it was before the change.
List<Section> keepBoardRanges(
  Iterable<Section> before,
  List<Section> sections,
  Set<String> changed, {
  Set<String> out = const {},
}) {
  (int, int) range(Section s) =>
      (s.boardStart, s.boardStart + boardsNeeded(s, out: out));
  bool overlaps((int, int) a, (int, int) b) =>
      a.$1 < a.$2 && b.$1 < b.$2 && a.$1 < b.$2 && b.$1 < a.$2;
  final was = {for (final s in before) s.id: range(s)};
  var allocated = [...sections];
  for (var i = 0; i < allocated.length; i++) {
    final s = allocated[i];
    if (!changed.contains(s.id)) continue;
    final others = [
      for (final o in allocated)
        if (o.id != s.id) o,
    ];
    // Whether [mine] takes boards of another section that it did not share
    // before.
    bool collides((int, int) mine) {
      final old = was[s.id];
      return others.any(
            (o) =>
                overlaps(mine, range(o)) &&
                (old == null ||
                    was[o.id] == null ||
                    !overlaps(old, was[o.id]!)),
          ) ||
          _liveBoards(others).any(
            (b) =>
                b >= mine.$1 &&
                b < mine.$2 &&
                (old == null || b < old.$1 || b >= old.$2),
          );
    }

    final room = (s.boardStart, s.boardStart + boardsWithRoom(s, out: out));
    if (!collides(room)) continue;
    if (_pushedDown(before, allocated, s, out) case final roomy?) {
      allocated = roomy;
      continue;
    }
    if (!collides(range(s))) continue;
    allocated[i] = s.copy(boardStart: nextBoard(others));
  }
  return allocated;
}

/// The sections of [e] with boards for the players [ids] being reinstated:
/// while they were withdrawn another section may have taken them.
List<Section> boardsForReinstated(Event e, Set<String> ids) {
  final out = e.withdrawnIds, back = ids.intersection(out);
  return keepBoardRanges(
    [
      for (final s in e.sections)
        s.copy(players: s.players.where((id) => !back.contains(id)).toList()),
    ],
    e.sections,
    {
      for (final s in e.sections)
        if (s.players.any(back.contains)) s.id,
    },
    out: out.difference(back),
  );
}

/// [sections] with those on the boards from [grown] on moved down to make
/// room for it. Null when that would move a section already paired while any
/// round is being played, or undo a layout where the director lets sections
/// share board numbers.
List<Section>? _pushedDown(
  Iterable<Section> before,
  List<Section> sections,
  Section grown,
  Set<String> out,
) {
  int size(Section s) => boardsNeeded(s, out: out);
  bool shared(Section a, Section b) =>
      a.boardStart < b.boardStart + size(b) &&
      b.boardStart < a.boardStart + size(a);
  final was = before.toList();
  final old = was.where((s) => s.id == grown.id).firstOrNull;
  if (old == null ||
      was.any((a) => was.any((b) => a.id != b.id && shared(a, b)))) {
    return null;
  }
  final others = [
    for (final s in sections)
      if (s.id != grown.id && s.players.isNotEmpty) s,
  ];
  var start = grown.boardStart;
  if (old.players.isEmpty && grown.rounds.isEmpty) {
    // Its first players: it goes after the sections listed before it.
    start = nextBoard([
      for (final s in sections.takeWhile((s) => s.id != grown.id))
        if (s.players.isNotEmpty) s,
    ]);
  }
  final starts = {grown.id: start};
  // The first board past the games needed so far, and past the room for them.
  var used = start + size(grown);
  var free = start + boardsWithRoom(grown, out: out);
  final after =
      [
        for (final (i, s) in others.indexed)
          if (s.boardStart >= start) (i, s),
      ]..sort((a, b) {
        final byBoard = a.$2.boardStart.compareTo(b.$2.boardStart);
        return byBoard != 0 ? byBoard : a.$1.compareTo(b.$1);
      });
  if (others.any(
    (s) => s.boardStart < start && s.boardStart + size(s) > start,
  )) {
    return null;
  }
  final playing = sections.any((s) => s.unresolvedRounds.isNotEmpty);
  for (final (_, s) in after) {
    var at = s.boardStart;
    if (at < used || at < free && s.rounds.isEmpty) {
      if (playing && s.rounds.isNotEmpty) return null;
      starts[s.id] = at = free;
    }
    used = max(used, at + size(s));
    free = max(free, at + boardsWithRoom(s, out: out));
  }
  final moved = [
    for (final s in sections)
      starts[s.id] == null ? s : s.copy(boardStart: starts[s.id]),
  ];
  // A paired round keeps its boards even where its section has shrunk.
  for (final s in moved.where((s) => starts.containsKey(s.id))) {
    for (final o in moved.where((o) => o.id != s.id)) {
      if (o.unresolvedRounds
          .expand((r) => r.games)
          .any(
            (g) => g.board >= s.boardStart && g.board < s.boardStart + size(s),
          )) {
        return null;
      }
    }
  }
  return moved;
}

/// Ids of the sections that moving all of [players] out would leave empty.
Set<String> sectionsEmptiedBy(Event e, Set<String> players) => {
  for (final s in e.sections)
    if (s.players.isNotEmpty && s.players.every(players.contains)) s.id,
};

/// Which of [incoming] are new to a roster of [existing] players, in order.
/// A member ID is identity; a name only identifies someone when either side
/// lacks an ID, so two members who share a name are both admitted.
List<Player> newEntries(Iterable<Player> existing, Iterable<Player> incoming) {
  // The 2C placeholder `00000000` identifies nobody.
  final ids = {
    for (final p in existing)
      if (isMemberId(p.memberId)) p.memberId,
  };
  // Name -> whether every entry with that name has a member ID.
  final names = <String, bool>{};
  void remember(Player p) {
    final key = nameKey(p.name);
    names[key] = (names[key] ?? true) && isMemberId(p.memberId);
  }

  existing.forEach(remember);
  final additions = <Player>[];
  for (final player in incoming) {
    final identified = isMemberId(player.memberId);
    if (identified && ids.contains(player.memberId)) continue;
    final allIdentified = names[nameKey(player.name)];
    if (allIdentified != null && !(allIdentified && identified)) {
      continue;
    }
    if (identified) ids.add(player.memberId);
    remember(player);
    additions.add(player);
  }
  return additions;
}

class TournamentException implements Exception {
  const TournamentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Official event dates are calendar dates, never instants: `2026-02-30` and
/// `2026-9-1` are rejected rather than normalized.
bool isEventDate(String date) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) return false;
  final parsed = DateTime.tryParse(date);
  return parsed != null && parsed.toIso8601String().startsWith(date);
}

/// What is wrong with a section's own first and last day, either of them
/// empty for the event's, or null. Whether they fall within the event is the
/// rating report's to check: the event's dates may be corrected later.
String? sectionDatesProblem(String start, String end) {
  if ((start.isNotEmpty && !isEventDate(start)) ||
      (end.isNotEmpty && !isEventDate(end))) {
    return 'Use a valid YYYY-MM-DD date, or leave it blank for the event\'s.';
  }
  return start.isNotEmpty && end.isNotEmpty && end.compareTo(start) < 0
      ? 'The section\'s last day cannot come before its first.'
      : null;
}

void validateEvent(Event e) {
  void require(bool ok, String message) {
    if (!ok) throw TournamentException(message);
  }

  require(e.name.trim().isNotEmpty, 'Give the event a name.');
  require(isEventDate(e.date), 'Use a valid YYYY-MM-DD event date.');
  require(
    e.endDate.isEmpty ||
        (isEventDate(e.endDate) && e.endDate.compareTo(e.date) >= 0),
    'The end date must be a valid YYYY-MM-DD date on or after the start date.',
  );
  require(
    e.players.map((p) => p.id).toSet().length == e.players.length,
    'Duplicate entry identity.',
  );
  require(
    e.sections.map((s) => s.id).toSet().length == e.sections.length,
    'Duplicate section identity.',
  );
  for (final s in e.sections) {
    final problem = sectionDatesProblem(s.startDate, s.endDate);
    require(problem == null, '${s.name}: $problem');
  }
  final assigned = <String>{};
  final gameIds = <String>{};
  final ids = e.players.map((p) => p.id).toSet();
  for (final p in e.players) {
    require(p.name.trim().isNotEmpty, 'Player names cannot be empty.');
    require(
      p.rating >= 0 && p.rating <= 4000,
      'Rating must be between 0 and 4000.',
    );
    // Files may hold the 2C placeholder `00000000` ("ID unavailable");
    // identity and rating checks treat it as no ID ([isMemberId]).
    require(
      p.memberId.isEmpty || RegExp(r'^\d{8}$').hasMatch(p.memberId),
      'US Chess IDs must contain eight digits.',
    );
    require(
      p.state.isEmpty || RegExp(r'^[A-Z]{2}$').hasMatch(p.state),
      'A player\'s state must be two capital letters.',
    );
    require(
      p.byes.entries.every((b) => b.key > 0 && b.value >= 0 && b.value <= 2),
      'Invalid bye reservation.',
    );
    final fideProblem = fideFieldsProblem(p);
    require(fideProblem == null, fideProblem ?? '');
    require(
      [
        p.pairingRating,
        p.prizeRating,
        p.foreignRating,
      ].every((r) => r >= 0 && r <= 4000),
      'Assigned ratings must be between 0 and 4000.',
    );
    require(p.fixedBoard >= 0, 'A fixed board number must be 1 or more.');
    require(
      p.reentryOf.isEmpty || (p.reentryOf != p.id && ids.contains(p.reentryOf)),
      'A re-entry must name an earlier entry in this event.',
    );
    require(
      p.irrevocableByes.every((r) => r > 0),
      'Invalid irrevocable bye round.',
    );
  }
  final liveBoards = <int>{};
  final livePeople = <String>{};
  require(
    e.fide.federation.isEmpty || isFederationCode(e.fide.federation),
    'The FIDE federation is three capital letters, such as USA.',
  );
  require(
    e.fide.officials.every((o) => o.$2.id.isEmpty || isFideId(o.$2.id)),
    'A FIDE ID is digits only, up to eleven.',
  );
  for (final code in e.fideTiebreaks) {
    require(
      tiebreakMethod(code)?.fide ?? false,
      'Unknown FIDE tie-break "$code".',
    );
  }
  for (final s in e.sections) {
    final sectionPeople = <String>{};
    require(
      !s.fideRated || fideFormats.contains(s.format),
      'FIDE rates Swiss, round-robin and quad sections only.',
    );
    require(
      !s.fideRated ||
          s.format != Format.swiss ||
          (!s.doubleGames &&
              (s.accelerated == Acceleration.none ||
                  s.accelerated == Acceleration.baku)),
      'A FIDE-rated Swiss plays one game per round; its only acceleration is the Baku method.',
    );
    require(
      s.accelerated != Acceleration.baku ||
          (s.fideRated && s.format == Format.swiss),
      'The Baku acceleration is for FIDE-rated Swiss sections.',
    );
    require(
      const {0, 1, 2}.contains(s.pabPoints) &&
          (s.pabPoints == 2 || (s.fideRated && s.format == Format.swiss)),
      'A pairing-allocated bye scores a win, a draw or nothing, and only a FIDE-rated Swiss changes it.',
    );
    require(
      s.fideRanking.isEmpty || fideRankingMethods.containsKey(s.fideRanking),
      'Unknown FIDE ranking method "${s.fideRanking}".',
    );
    if (s.quadPairings.isNotEmpty) {
      require(
        s.quadPairings.length == 3 &&
            s.quadPairings.every(
              (r) =>
                  r.length == 4 &&
                  r.toSet().length == 4 &&
                  r.every((slot) => slot >= 0 && slot < 4),
            ),
        'A manual quad schedule needs four distinct roster slots in each of three rounds.',
      );
      final opponents = <String>{};
      for (final row in s.quadPairings) {
        for (var i = 0; i < 4; i += 2) {
          final pair = [row[i], row[i + 1]]..sort();
          require(
            opponents.add(pair.join('-')),
            'A quad must pair each opponent once.',
          );
        }
      }
    }
    require(
      s.name.trim().isNotEmpty && s.plannedRounds > 0 && s.boardStart > 0,
      'Invalid section settings.',
    );
    require(['', 'crenshaw'].contains(s.rrTable), 'Invalid round-robin table.');
    final partnered = <String>{};
    for (final pair in s.partners) {
      require(
        pair.length == 2 &&
            pair[0] != pair[1] &&
            pair.every((id) => s.players.contains(id) && partnered.add(id)),
        'A bughouse partnership is two distinct players of the section, each in one partnership.',
      );
    }
    require(
      s.format != Format.bughouse || s.unrated,
      'Bughouse sections are always unrated.',
    );
    for (final id in s.players) {
      require(
        ids.contains(id) && assigned.add(id),
        'An entry belongs to more than one active section.',
      );
      require(
        sectionPeople.add(e.player(id).personId ?? id),
        'A person cannot have two entries in the same section.',
      );
    }
    final liveGames = s.unresolvedRounds.expand((r) => r.games).toList();
    if (liveGames.isNotEmpty) {
      final sectionBoards = liveGames.map((g) => g.board).toSet();
      for (final board in sectionBoards) {
        require(
          liveBoards.add(board),
          'Two active sections reserve the same board.',
        );
      }
      final people = liveGames
          .where((g) => !g.outcome.resolved)
          .expand((g) => [g.white, g.black])
          .toSet();
      for (final id in people) {
        require(ids.contains(id), 'Unknown player in an active round.');
        require(
          livePeople.add(e.player(id).personId ?? id),
          'A person is scheduled in two active sections.',
        );
      }
    }
    for (var i = 0; i < s.rounds.length; i++) {
      final r = s.rounds[i];
      require(r.number == i + 1, 'Round history must be consecutive.');
      final participants = <String>{};
      final boards = <String>{};
      for (final g in r.games) {
        require(gameIds.add(g.id), 'Duplicate game identity.');
        require(
          g.pairingAssumption == null ||
              (!g.outcome.resolved &&
                  g.pairingAssumption!.played &&
                  !g.pairingAssumption!.unusual &&
                  g.pairingReason.trim().isNotEmpty),
          'A temporary pairing treatment needs an unresolved game and a reason.',
        );
        require(
          !g.outcome.unusual && !(g.prizeOutcome?.unusual ?? false) ||
              s.unrated,
          'US Chess cannot report ½–0, 0–½ or a played 0–0. Use them only in a section US Chess does not rate.',
        );
        require(
          !g.shortGame ||
              (s.fideRated && g.outcome.played && !g.outcome.unusual),
          'Only a played 1–0, ½–½ or 0–1 in a FIDE-rated section can be marked as lasting less than one move.',
        );
        require(
          ids.contains(g.white) && ids.contains(g.black) && g.white != g.black,
          'A game needs two distinct registered entries.',
        );
        require(
          g.board > 0 && boards.add('${g.board}/${g.leg}'),
          'Board collision inside a round.',
        );
        require(
          participants.add('${g.white}/${g.leg}') &&
              participants.add('${g.black}/${g.leg}'),
          'A player is paired twice in one leg.',
        );
      }
      for (final b in r.byes) {
        // Messages name the player and round, built only on a failure.
        String where() => 'round ${r.number} of ${s.name}';
        if (!ids.contains(b.player)) {
          require(false, 'A bye in ${where()} is for an unregistered player.');
        }
        if (!participants.add('${b.player}/1')) {
          require(
            false,
            '${e.player(b.player).name} has a bye and another game or bye '
            'in ${where()}.',
          );
        }
        final full = s.doubleGames ? 4 : 2;
        if (b.points < 0 || b.points > full) {
          require(
            false,
            '${e.player(b.player).name}\'s bye in ${where()} is worth '
            '${b.points} half-points; a bye there is worth 0 to $full.',
          );
        }
      }
    }
  }
}

/// "1 player", "2 players".
String counted(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

/// [names] as they are said in a sentence: "Open", "Open and U1800",
/// "Open, U1800 and U1400". For sections and rounds: players' names are
/// written "Last, First", so a list of them is joined with semicolons.
String nameList(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} and ${names.last}';
