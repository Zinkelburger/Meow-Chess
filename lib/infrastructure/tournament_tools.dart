import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../application/failures.dart';
import '../application/tournament_controller_core.dart';
import '../domain/event_check.dart';
import '../domain/fide.dart';
import '../domain/knockout.dart';
import '../domain/ladder.dart';
import '../domain/model.dart';
import '../domain/prizes.dart';
import '../domain/pairing.dart';
import '../domain/pairing_quality.dart';
import '../domain/section_rules.dart';
import '../domain/standings.dart';
import '../domain/team_standings.dart';
import '../domain/us_chess.dart';
import 'dbf_export.dart';
import 'fide_export.dart';
import 'publish_file.dart';
import 'reports.dart';
import 'sqlite_event_repository.dart';

Json _string([String? description]) => {
  'type': 'string',
  'description': ?description,
};
Json _integer(int minimum) => {'type': 'integer', 'minimum': minimum};

/// A section's planned rounds, as the section panel allows them.
const _rounds = {'type': 'integer', 'minimum': 1, 'maximum': 32};
Json _object(Json properties, [List<String> required = const []]) => {
  'type': 'object',
  'properties': properties,
  'required': required,
  'additionalProperties': false,
};
Json _array(Json items) => {'type': 'array', 'items': items};

/// Bughouse partnerships: pairs of player IDs; replaces the whole list.
final _partners = {
  ..._array(_array(_string())),
  'description':
      'Bughouse partnerships as pairs of player IDs; replaces the list. Only before round 1.',
};

/// Knockout bracket settings; `rounds` (the bracket as played) is kept.
final _bracket = {
  ..._object({
    'gamesPerMatch': _integer(1),
    'tiebreak': _enum(knockoutTiebreakLabels.keys),
    'seeds': _array(_string('Player ID')),
  }),
  'description':
      'Knockout: gamesPerMatch (1 or 2), tiebreak (none = director decides, rapid, blitz, armageddon), seeds (player IDs in seeding order; frozen at round 1). Games per match and seeds are fixed once round 1 is posted.',
};
Json _enum(Iterable<String> values) => {
  'type': 'string',
  'enum': values.toList(),
};
const _bool = {'type': 'boolean'};

final _metadata = <String, dynamic>{
  for (final key in [
    'name',
    'date',
    'endDate',
    'timeControl',
    'venue',
    'tdId',
    'assistantTdId',
    'otherTdIds',
    'affiliateId',
    'city',
    'state',
    'zip',
    'level',
    'notes',
  ])
    key: _string(),
  'practice': _bool,
  'useTiebreaks': _bool,
  // Chapter 10: reported through the online rating categories.
  'online': _bool,
  // Rule 34B: the posted order by method code; empty restores the US Chess
  // default (34E for a Swiss, 34F for a round robin or quad).
  'tiebreaks': {
    'type': 'array',
    'items': {
      'type': 'string',
      'enum': [
        for (final m in TiebreakMethod.values)
          if (!m.fide) m.code,
      ],
    },
  },
  // C.07: the FIDE order for FIDE-rated sections, by TRF code; empty
  // restores Meow-Chess's default (BH/C1, BH, SB, DE, WIN for a Swiss;
  // DE, WIN, SB, KS for a round robin).
  'fideTiebreaks': {
    'type': 'array',
    'items': {
      'type': 'string',
      'enum': [
        for (final m in TiebreakMethod.values)
          if (m.fide) m.code,
      ],
    },
  },
  // FIDE registration for FIDE-rated sections (TRF records 032, 102, 112).
  'fide': {
    ..._object({
      'federation': _string('Three-letter FIDE federation; default USA.'),
      'chiefArbiter': _string(),
      'chiefArbiterId': _string('FIDE ID'),
      'deputies': _array(_object({'name': _string(), 'id': _string()})),
    }),
    'description':
        'FIDE officials and federation for the FIDE report; replaces the stored object.',
  },
};
final _playerFields = <String, dynamic>{
  for (final key in [
    'name',
    'memberId',
    'state',
    'reportName',
    'club',
    'team',
    'notes',
    'ratingNote',
    'foreignFederation',
    // FIDE identity (TRF record 001): ID, title (GM, IM, WGM, FM, WIM, CM,
    // WFM, WCM), three-letter federation, YYYY or YYYY-MM-DD, m or w.
    'fideId',
    'title',
    'federation',
    'birthDate',
    'sex',
  ])
    key: _string(),
  'fideStandard': {'type': 'integer', 'minimum': 0, 'maximum': 3500},
  'fideRapid': {'type': 'integer', 'minimum': 0, 'maximum': 3500},
  'fideBlitz': {'type': 'integer', 'minimum': 0, 'maximum': 3500},
  'rating': {'type': 'integer', 'minimum': 0, 'maximum': 4000},
  // Rules 28E/28F: TD-assigned ratings (0 = use the published rating), the
  // stated cause (28E2), a disclosed foreign rating (28C2/28D1) and rule 36.
  'pairingRating': {'type': 'integer', 'minimum': 0, 'maximum': 4000},
  'prizeRating': {'type': 'integer', 'minimum': 0, 'maximum': 4000},
  'foreignRating': {'type': 'integer', 'minimum': 0, 'maximum': 4000},
  'computer': _bool,
  // Rule 20M3 / 35: a fixed board (0 = none). Rule 28S: the earlier entry
  // this re-entry replaces.
  'fixedBoard': _integer(0),
  'reentryOf': _string('Player ID of the earlier entry; empty for none.'),
  'checkedIn': _bool,
  'withdrawn': _bool,
};
final _swissFields = <String, dynamic>{
  'accelerated': {
    ..._enum(['', 'addedScore', 'adjustedRating', 'sixths', 'baku']),
    'description':
        'Rule 28R accelerated pairings for rounds 1–2: addedScore (28R1), adjustedRating (28R2) or sixths (28R3). A FIDE-rated Swiss may use only baku, the Baku Acceleration Method (C.04.7). Set before round 1.',
  },
  'pabPoints': {
    'type': 'integer',
    'minimum': 0,
    'maximum': 2,
    'description':
        'FIDE-rated Swiss only (C.04.1 3): half-points the pairing-allocated bye scores, 2 (a win, the default), 1 (a draw) or 0. Set before round 1.',
  },
  'avoidTeammates': {
    ..._bool,
    'description': 'Rule 28N1: keep team-mates apart by the plus-two method.',
  },
  'unrated': {
    ..._bool,
    'description':
        'Leave the section out of the US Chess rating report (ladders, unrated events). Bughouse is always unrated.',
  },
  'fideRated': {
    ..._bool,
    'description':
        'FIDE rated: Swiss, round-robin and quad sections only. With unrated false the section is dual rated; with unrated true it is FIDE only. A FIDE-rated Swiss is paired by the FIDE Dutch system (C.04.3) and set before round 1.',
  },
  'fideRanking': {
    ..._enum(['', ...fideRankingMethods.keys]),
    'description':
        'TRF record 172: how pairing numbers rank players. Empty: FIDON for dual-rated sections, FIDE for FIDE-only.',
  },
  'variations': {
    ..._array(_enum(swissVariations)),
    'description':
        'Announced pairing variations by rule number: 29E4a, 29E4b, 29E4d, 29E5h (colors); 28L2a (bye to a higher-rated player for colors); 29I or 29I2 (full or partial class pairings in the last round; classes from the class prizes, else 200-point classes); 29J (unrateds on plus scores paired together); 28S5latest (re-entries carry the latest score instead of the better one).',
  },
};
final _byeRules = _object({
  'lastHalfByeRound': _integer(0),
  'maxHalfByes': _integer(0),
  'deadlineMinutes': _integer(0),
  'irrevocableFromRound': _integer(0),
});
final _prizeTable = _object({
  'basedOn': _integer(0),
  'fundCents': _integer(0),
  'withdrawnEligible': _bool,
  'unratedCapCents': _integer(0),
  'list': _array(
    _object(
      {
        'id': _string(),
        'label': _string(),
        'kind': _enum(PrizeKind.values.map((k) => k.code)),
        'place': _integer(1),
        'min': _integer(0),
        'max': _integer(0),
        'points': _integer(0),
        'cents': _integer(0),
        'trophy': _bool,
        'item': _string(
          'The indivisible award, such as Trophy or Medal; naming one makes trophy true.',
        ),
        'guaranteed': _bool,
        'eligible': _array(_string('Player ID')),
      },
      ['id'],
    ),
  ),
});

/// Scholastic team awards (Scholastic Regulations 10.2, rule 31A1).
final _teamAwards = {
  ..._object({
    'method': _enum(['off', ...TeamScoring.values.map((m) => m.code)]),
    'counting': _integer(1),
    'minPlayers': _integer(1),
  }),
  'description':
      'Scholastic team awards, scored from Player.team: method topN (sum of the top N individual scores, Scholastic Regulations 10.2.1) or rollins (31A1: each player earns field size minus place; top N add up), or off to remove them. counting is N (default 4; 3 at Grade Nationals and blitz); minPlayers is the fewest players for a team prize (default 2, 10.2.2). Team ties: total Modified Median, Solkoff, Sonneborn-Berger, Cumulative of the counting players, then a coin flip (12.3.3). Team prizes are prize-list entries with kind team.',
};
final _gameFields = _object(
  {
    'white': _string('Player ID'),
    'black': _string('Player ID'),
    'board': _integer(1),
    'leg': {
      'type': 'integer',
      'enum': [1, 2],
    },
  },
  ['white', 'black', 'board'],
);
final _byeFields = _object(
  {
    'player': _string('Player ID'),
    'points': {'type': 'integer', 'minimum': 0, 'maximum': 4},
    'reason': _string(),
    'allocated': _bool,
  },
  ['player', 'points', 'reason'],
);

/// Local tools share the GUI controller, repository, reports and domain rules.
/// One connection owns one event; close it before opening that file in the GUI.
class TournamentTools {
  /// Event files live under [directory]. [now] is the clock the rating
  /// checks compare the event dates with (an event cannot end after today).
  TournamentTools(String directory, {this.now = DateTime.now})
    : root = Directory(directory).absolute..createSync(recursive: true);
  final Directory root;
  final DateTime Function() now;
  TournamentControllerCore? _controller;
  final _proposals = <String, PairingBatch>{};
  TournamentControllerCore get controller =>
      _controller ??
      (throw const TournamentException('Open or create an event first.'));
  Event get event =>
      controller.event ??
      (throw const TournamentException('This file has no event.'));

  static List<Json> get definitions {
    Json tool(
      String name,
      String description,
      Json properties, {
      List<String> required = const [],
      bool write = false,
    }) => {
      'name': name,
      'description': description,
      'inputSchema': _object(
        {...properties, if (write) 'expectedRevision': _integer(1)},
        [...required, if (write) 'expectedRevision'],
      ),
      'annotations': {
        'readOnlyHint': [
          'get_event',
          'standings',
          'prize_report',
          'check_event',
          'propose_pairings',
          'rating_preflight',
        ].contains(name),
        'destructiveHint': write,
        'openWorldHint': false,
      },
    };
    return [
      tool(
        'create_event',
        'Create a new .meow event inside the configured data directory. Never overwrites. Dates are YYYY-MM-DD. Practice defaults to true.',
        {'path': _string(), ..._metadata},
        required: ['path', 'name', 'date'],
      ),
      tool(
        'open_event',
        'Open an existing .meow file inside the data directory. Close it in the GUI first.',
        {'path': _string()},
        required: ['path'],
      ),
      tool('close_event', 'Release the event file so the GUI can open it.', {}),
      tool(
        'get_event',
        'Read the complete event, IDs, current revision, rounds and results.',
        {},
      ),
      tool(
        'update_event',
        'Edit event and rating-report metadata. Practice is fixed when the event is created.',
        _metadata,
        write: true,
      ),
      tool(
        'add_players',
        'Register players atomically. IDs are returned; no silent duplicate skipping.',
        {
          'players': _array(_object(_playerFields, ['name'])),
        },
        required: ['players'],
        write: true,
      ),
      tool(
        'update_player',
        'Edit a player, including check-in, withdrawal, rating and report identity.',
        {'playerId': _string(), ..._playerFields},
        required: ['playerId'],
        write: true,
      ),
      tool(
        'create_section',
        'Create a section with explicitly selected unassigned players. Scores use integer half-points.',
        {
          'name': _string(),
          'players': _array(_string()),
          'format': _enum(Format.values.map((v) => v.name)),
          'plannedRounds': _rounds,
          'boardStart': _integer(1),
          'doubleGames': _bool,
          'ratingCeiling': _integer(0),
          'ratingFloor': _integer(0),
          'timeControl': _string('Blank inherits the event default.'),
          'startDate': _string(
            'YYYY-MM-DD, for a section with its own schedule. Blank is the event\'s first day.',
          ),
          'endDate': _string('YYYY-MM-DD. Blank is the event\'s last day.'),
          'sideGames': _bool,
          'rrTable': _enum(['', crenshawTable]),
          'doubleCycle': _bool,
          'homeTeam': _string('Scheveningen: the team label of side A.'),
          ..._swissFields,
          'partners': _partners,
          'bracket': _bracket,
        },
        required: ['name', 'players', 'format', 'plannedRounds', 'boardStart'],
        write: true,
      ),
      tool(
        'update_section',
        'Edit a section\'s name, time control (blank inherits the event default), dates, planned rounds, first board, prize table or team awards. Format changes are GUI-only.',
        {
          'sectionId': _string(),
          'name': _string(),
          'timeControl': _string('Blank inherits the event default.'),
          'startDate': _string(
            'YYYY-MM-DD, for a section with its own schedule. Blank is the event\'s first day.',
          ),
          'endDate': _string('YYYY-MM-DD. Blank is the event\'s last day.'),
          'plannedRounds': _rounds,
          'boardStart': _integer(1),
          'rrTable': _enum(['', crenshawTable]),
          'doubleCycle': _bool,
          'homeTeam': _string('Scheveningen: the team label of side A.'),
          ..._swissFields,
          'byeRules': _byeRules,
          'partners': _partners,
          'bracket': _bracket,
          'prizes': {
            ..._prizeTable,
            'description':
                'Rules 32–33 prize table; replaces the whole table (team awards are kept). Amounts are cents; points are half-points; class min/max are inclusive, under max is exclusive; eligible lists player IDs for junior/senior prizes; kind team is a place among the teams.',
          },
          'teamAwards': _teamAwards,
        },
        required: ['sectionId'],
        write: true,
      ),
      tool(
        'advance_knockout',
        'Knockout: record the director\'s decision on a drawn match when the section plays no tie-break games. The chosen player advances from the match on that board; the reason is kept in the bracket and the history.',
        {
          'sectionId': _string(),
          'board': _integer(1),
          'playerId': _string('Player ID'),
          'reason': _string(),
        },
        required: ['sectionId', 'board', 'playerId'],
        write: true,
      ),
      tool(
        'pair_side_game',
        'Choose any two registered people and post an independent side game. Creates Side Games and separate entries as needed. Resolve main games first; no score carries over.',
        {'white': _string(), 'black': _string(), 'sectionId': _string()},
        required: ['white', 'black'],
        write: true,
      ),
      tool(
        'add_section_entry',
        'Enter an existing person separately in another unstarted section. Keeps identity; starts a separate score.',
        {'playerId': _string(), 'sectionId': _string()},
        required: ['playerId', 'sectionId'],
        write: true,
      ),
      tool(
        'draw_lots',
        'Rule 30A: assign a round-robin or quad section\'s pairing numbers by lot (seeded shuffle, recorded in history). Only before round 1.',
        {'sectionId': _string(), 'seed': _integer(0)},
        required: ['sectionId'],
        write: true,
      ),
      tool(
        'set_partners',
        'Set a bughouse section\'s partnerships (pairs of player IDs; replaces the list). Players left out sit out with a zero-point bye. Only before round 1.',
        {'sectionId': _string(), 'partners': _partners},
        required: ['sectionId', 'partners'],
        write: true,
      ),
      tool(
        'make_quads',
        'Group the entire roster by rating into quads and a bottom Swiss. Only before play.',
        {},
        write: true,
      ),
      tool(
        'make_holland',
        'Rule 30H/30I: split the unassigned roster (or the given players) by rating into Holland preliminary round robins (Prelim 1, …), balanced by snake seeding or, with unbalanced, the top-rated in Prelim 1. Only before play.',
        {
          'groups': _integer(2),
          'qualifiers': {
            ..._integer(1),
            'description': 'How many advance from each prelim (30H).',
          },
          'unbalanced': _bool,
          'players': _array(_string('Player ID')),
        },
        required: ['groups', 'qualifiers'],
        write: true,
      ),
      tool(
        'make_holland_final',
        'Create the Final round robin of a Holland group once every prelim has finished: the qualifiers by standings and tie-breaks enter it separately with a fresh score. A tie on every tie-break at the cut is broken by lot (seed).',
        {
          'group': _string('The holland.group of the prelims.'),
          'seed': _integer(0),
        },
        required: ['group'],
        write: true,
      ),
      tool(
        'move_players',
        'Move entries through the same rules as the GUI. Players who are in no section and join a section that is already paired are late entries: allowed while a round is in progress, no reason needed, and each gets a bye on every posted round (half a point where the section byeRules allow it, otherwise zero; missedRoundByes overrides per round). Moving or combining after play started needs a reason; played games stay reported in their original section.',
        {
          'players': _array(_string()),
          'sectionId': _string(),
          'reason': _string(),
          'missedRoundByes': {
            'type': 'object',
            'description':
                'Late entries only: round number → 0 (zero-point) or 1 (half-point) bye for that missed round.',
            'additionalProperties': {
              'type': 'integer',
              'minimum': 0,
              'maximum': 1,
            },
          },
          'unpair': {
            'type': 'boolean',
            'description':
                'True also takes back, in the same step, a round that is paired and not started in a section involved; pair those sections again afterwards. Without it such a round refuses the move. A round with a result is never touched.',
          },
        },
        required: ['players', 'sectionId'],
        write: true,
      ),
      tool(
        'remove_players',
        'Remove entries that never played. Once their section is paired, withdraw them with update_player instead.',
        {'players': _array(_string())},
        required: ['players'],
        write: true,
      ),
      tool(
        'reserve_bye',
        'Reserve a future bye: points 0, 1, 2 mean zero, half, full point. Half-point byes follow the section byeRules (22C1–22C4); irrevocable declares the bye irrevocable (22C4), and a cancelled irrevocable bye scores a later win as a draw for prizes (22C5). For a round already posted in which the player has no game (a late entrant\'s missed round), points 0 or 1 changes that round\'s bye.',
        {
          'playerId': _string(),
          'round': _integer(1),
          'points': {'type': 'integer', 'minimum': 0, 'maximum': 2},
          'irrevocable': _bool,
        },
        required: ['playerId', 'round', 'points'],
        write: true,
      ),
      tool(
        'cancel_bye',
        'Cancel a reserved bye. An irrevocable declaration stays unless irrevocable is false (rule 22C5).',
        {'playerId': _string(), 'round': _integer(1), 'irrevocable': _bool},
        required: ['playerId', 'round'],
        write: true,
      ),
      tool(
        'hold_out_non_reporters',
        'Rules 29H3/29H4: for unreported games in the last posted round, score each as a double forfeit (doubleForfeit) or give both players half-point byes for the next round (halfPointByes), in one revision.',
        {
          'sectionId': _string(),
          'treatment': _enum(NonReporterTreatment.values.map((t) => t.name)),
        },
        required: ['sectionId', 'treatment'],
        write: true,
      ),
      tool(
        'log_ruling',
        'Rules 13I, 20K, 18G, 21H–21L: log a ruling, penalty, appeal or adjudication. Appeals are due within 30 minutes of the ruling (21H1); appeals to US Chess within ten days of the event (21L1).',
        {
          'kind': _enum(['ruling', 'penalty', 'appeal', 'adjudication']),
          'text': _string(),
          'round': _integer(0),
          'sectionId': _string(),
          'players': _array(_string('Player ID')),
          'decidedBy': _string(),
          'outcome': _string(),
        },
        required: ['kind', 'text'],
        write: true,
      ),
      tool(
        'propose_pairings',
        'Preview the next round. Returns a proposalId for post_pairings. No event changes.',
        {'sectionId': _string()},
      ),
      tool(
        'post_pairings',
        'Post a previously reviewed proposal. Stale proposals are rejected.',
        {'proposalId': _string()},
        required: ['proposalId'],
        write: true,
      ),
      tool(
        'post_manual_round',
        'Post a documented manual next round (for historical replay or TD-directed pairings). Every active section player needs games or an explicit bye; double games require reversed colors. Enter results separately.',
        {
          'sectionId': _string(),
          'reason': _string(),
          'games': _array(_gameFields),
          'byes': _array(_byeFields),
        },
        required: ['sectionId', 'reason', 'games', 'byes'],
        write: true,
      ),
      tool(
        'record_ladder_game',
        'Ladder: record one challenge game and reorder the ladder in the same change. Positions are the order of the section\'s players (first = #1). A player may challenge up to $ladderChallengeRange places above; a win (also by forfeit) takes the loser\'s place and everyone between moves down one; a draw or loss changes nothing. The result is from the challenger\'s side; the challenger has Black unless challengerWhite.',
        {
          'sectionId': _string(),
          'challenger': _string('Player ID'),
          'defender': _string('Player ID'),
          'result': _enum(ChallengeResult.values.map((r) => r.name)),
          'challengerWhite': _bool,
          'reason': _string('Optional note on the game.'),
        },
        required: ['sectionId', 'challenger', 'defender', 'result'],
        write: true,
      ),
      tool(
        'set_ladder_order',
        'Ladder: the director\'s reordering. List every player of the section exactly once, top first, with the reason.',
        {
          'sectionId': _string(),
          'players': _array(_string('Player ID')),
          'reason': _string(),
        },
        required: ['sectionId', 'players', 'reason'],
        write: true,
      ),
      tool(
        'repair_round',
        'Rule 29G3 selective re-pairing of the latest posted Swiss round: keep the listed games (those already started) and re-pair every other board as a separate group by the normal methods, e.g. after a player withdrew once pairings were posted (withdraw them first with update_player). The round\'s full-point bye holder rejoins the group. Boards being re-paired must have no result.',
        {
          'sectionId': _string(),
          'keep': _array(_string('Game ID to keep')),
          'reason': _string(),
        },
        required: ['sectionId', 'keep', 'reason'],
        write: true,
      ),
      tool(
        'unpair_round',
        'Take back the pairings of a section\'s latest round before it starts: no result, no start, no assumed result. Requested byes stay requested. Refused for a knockout.',
        {'sectionId': _string()},
        required: ['sectionId'],
        write: true,
      ),
      tool(
        'start_round',
        'Mark the posted round started.',
        {'sectionId': _string()},
        required: ['sectionId'],
        write: true,
      ),
      tool(
        'record_result',
        'Record or correct a game. A correction affecting later rounds requires a reason.',
        {
          'gameId': _string(),
          'outcome': _enum(Outcome.values.map((v) => v.name)),
          'reason': _string(),
        },
        required: ['gameId', 'outcome'],
        write: true,
      ),
      tool(
        'standings',
        'Read points, ranks, tie-breaks and played counts. Points are integer half-points. Each section lists its posted tie-break order (rule 34) and each row carries the values in that order, with each value in its method\'s unit and as a number.',
        {},
      ),
      tool(
        'rating_preflight',
        'Read export blockers without changing anything.',
        {},
      ),
      tool(
        'prize_report',
        'Read the prize allocation (rules 32–33) for one section or all: paid amounts, who wins what, and the pooling arithmetic.',
        {'sectionId': _string()},
      ),
      tool(
        'check_event',
        'Read the event check for one section or all: findings (fix, look, note) such as repeat pairings, a third game with one color, players without a game or bye, byes past the announced limit and one person entered twice; every check that ran or did not apply; and each Swiss round\'s pairing quality as count/of tallies. Changes nothing.',
        {'sectionId': _string()},
      ),
      tool(
        'export_event',
        'Write JSON, CSV, text crosstable and wall chart, preflight and (when valid) the three DBFs into a NEW directory, plus one FIDE TRF26 file per FIDE-rated section when its checks pass. Never submits results. Returns DBF and FIDE blockers.',
        {
          'directory': _string(),
          'sectionId': _string(
            'Optional: export only this section as a separate package.',
          ),
        },
        required: ['directory'],
      ),
      tool(
        'backup_event',
        'Save an independent .meow copy to a new path.',
        {'path': _string()},
        required: ['path'],
      ),
      tool(
        'undo',
        'Undo the last change. Structural or multiple-result losses require acceptLosses=true.',
        {'acceptLosses': _bool},
        write: true,
      ),
      tool(
        'redo',
        'Redo a change. Structural or multiple-result losses require acceptLosses=true.',
        {'acceptLosses': _bool},
        write: true,
      ),
    ];
  }

  String _path(String value) {
    if (value.trim().isEmpty) throw const TournamentException('Choose a path.');
    final path = p.normalize(p.join(root.path, value));
    final canonicalRoot = root.resolveSymbolicLinksSync();
    // Resolve existing parents too: a symlink cannot escape the selected root.
    var ancestor = path;
    final suffix = <String>[];
    while (true) {
      final type = FileSystemEntity.typeSync(ancestor, followLinks: false);
      if (type == FileSystemEntityType.link &&
          FileSystemEntity.typeSync(ancestor) ==
              FileSystemEntityType.notFound) {
        throw const TournamentException('Broken symbolic link in path.');
      }
      if (type.isDirectoryOrFile) break;
      suffix.insert(0, p.basename(ancestor));
      final parent = p.dirname(ancestor);
      if (parent == ancestor) throw const TournamentException('Invalid path.');
      ancestor = parent;
    }
    final canonical = p.joinAll([
      File(ancestor).resolveSymbolicLinksSync(),
      ...suffix,
    ]);
    if (!p.isWithin(canonicalRoot, canonical)) {
      throw const TournamentException(
        'Path must be inside the configured data directory.',
      );
    }
    return canonical;
  }

  /// Metadata is checked when it changes, so automation cannot store a value
  /// the rating report would later refuse without saying so.
  void _checkMetadata(Json args) {
    _checkControl(args['timeControl'] as String?);
    final atd = args['assistantTdId'] as String?;
    if (atd != null && atd.isNotEmpty && !isMemberId(atd)) {
      throw const TournamentException(
        'The assistant chief TD\'s US Chess ID has eight digits.',
      );
    }
    if (otherTdProblem((args['otherTdIds'] ?? '') as String)
        case final problem?) {
      throw TournamentException(problem);
    }
    if (args['tiebreaks'] case final List<dynamic> codes) {
      if (tiebreakCodesProblem(List<String>.from(codes)) case final problem?) {
        throw TournamentException(problem);
      }
    }
    if (args['fideTiebreaks'] case final List<dynamic> codes) {
      if (fideTiebreakCodesProblem(List<String>.from(codes))
          case final problem?) {
        throw TournamentException(problem);
      }
    }
  }

  void _checkControl(String? control) {
    if (control != null && control.trim().isNotEmpty) {
      TimeControl.parse(control);
    }
  }

  void close() {
    _controller?.dispose();
    _controller = null;
    _proposals.clear();
  }

  Json _summary() => {
    'revision': event.revision,
    'name': event.name,
    'players': event.players.length,
    'sections': event.sections.length,
  };

  /// Runs a tool. The reply carries a `warning` whenever the event's file or
  /// its backups need the director, as the app's banners do: nothing else
  /// would tell someone working from here that the file has been moved.
  Future<Json> call(String name, Json args) async {
    final reply = await _call(name, args);
    final c = _controller;
    if (c == null) return reply;
    c.checkFile();
    await c.backupIfDue();
    final warnings = [
      ?reply['warning'] as String?,
      ?c.fileWarning,
      ?c.openNotice,
      ?c.backupWarning,
    ];
    // Said once, as the app says it until it is dismissed.
    if (c.openNotice != null) c.dismissOpenNotice();
    return warnings.isEmpty ? reply : {...reply, 'warning': warnings.join(' ')};
  }

  Future<Json> _call(String name, Json args) async {
    final definition = definitions.where((d) => d['name'] == name).firstOrNull;
    if (definition == null) throw ArgumentError('Unknown tool: $name');
    _validate(args, definition['inputSchema'] as Json, 'arguments');
    if ((definition['inputSchema']['required'] as List).contains(
          'expectedRevision',
        ) &&
        args['expectedRevision'] != event.revision) {
      throw const TournamentException(
        'Stale revision. Read get_event and review the current state before retrying.',
      );
    }
    switch (name) {
      case 'create_event':
      case 'open_event':
        final path = _path(args['path'] as String);
        if (p.extension(path) != '.meow') {
          throw const TournamentException('Use a .meow filename.');
        }
        if (name == 'create_event' &&
            FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
          throw const TournamentException(
            'That file already exists. Choose a new path.',
          );
        }
        if (name == 'open_event' && !File(path).existsSync()) {
          throw const TournamentException('That event file does not exist.');
        }
        if (_controller != null) {
          throw const TournamentException('Close the current event first.');
        }
        Event? initial;
        if (name == 'create_event') {
          initial = Event.fromJson({
            ...Event(
              id: 'pending',
              name: args['name'] as String,
              date: args['date'] as String,
              practice: true,
            ).toJson(),
            for (final key in _metadata.keys)
              if (args.containsKey(key)) key: args[key],
          });
          _checkMetadata(args);
          validateEvent(initial);
        }
        Directory(p.dirname(path)).createSync(recursive: true);
        final next = TournamentControllerCore(SqliteEventRepository(path));
        try {
          if (initial != null) {
            next.change(
              'Create event via automation',
              Event.fromJson({...initial.toJson(), 'id': next.newId()}),
            );
          }
          if (next.event == null) {
            throw const TournamentException('This file has no event.');
          }
          _controller = next;
        } catch (_) {
          next.dispose();
          // A failed create must not leave an empty file that blocks a retry.
          if (initial != null) {
            for (final suffix in ['', '-wal', '-shm', '-journal']) {
              try {
                final leftover = File('$path$suffix');
                if (leftover.existsSync()) leftover.deleteSync();
              } on FileSystemException {
                // Report the original failure rather than the cleanup.
              }
            }
          }
          rethrow;
        }
        return {'path': path, ...event.toJson()};
      case 'close_event':
        close();
        return {'closed': true};
      case 'get_event':
        return event.toJson();
      case 'update_event':
        if (event.practice && args['practice'] == false) {
          throw const TournamentException(
            'This event is a practice copy and stays one, so it cannot produce a rating report. Create a new event with practice set to false.',
          );
        }
        if (!event.practice && args['practice'] == true) {
          // Practice is permanent and undo cannot remove it, so a rated event
          // is never converted in place.
          throw const TournamentException(
            'A rated event cannot be turned into a practice copy, because that cannot be undone. Back it up and create a separate event with practice set to true.',
          );
        }
        _checkMetadata(args);
        controller.change(
          'Edit event via automation',
          Event.fromJson({
            ...event.toJson(),
            for (final key in _metadata.keys)
              if (args.containsKey(key)) key: args[key],
          }),
        );
      case 'add_players':
        final additions = (args['players'] as List)
            .map(
              (value) => Player.fromJson({
                ...Player(
                  id: controller.newId(),
                  name: value['name'] as String,
                ).toJson(),
                ...(value as Map).cast<String, dynamic>(),
              }),
            )
            .toList();
        controller.registerPlayers(
          additions,
          action: 'Register ${additions.length} players via automation',
        );
        return {
          ..._summary(),
          'added': additions.map((p) => p.toJson()).toList(),
        };
      case 'update_player':
        final old = event.player(args['playerId'] as String);
        controller.savePlayer(
          Player.fromJson({
            ...old.toJson(),
            for (final key in _playerFields.keys)
              if (args.containsKey(key)) key: args[key],
          }),
        );
      case 'create_section':
        final ids = List<String>.from(args['players'] as Iterable);
        // Refused as the section panel refuses it; automation also leaves
        // a player's current section to move_players.
        controller.checkNewSectionPlayers(ids);
        for (final id in ids) {
          if (event.sectionOf(id) != null) {
            throw const TournamentException(
              'Player already has a section; use move_players.',
            );
          }
        }
        final name = controller.checkNewSectionSettings(
          args['name'] as String,
          args['plannedRounds'] as int,
          event.sections,
        );
        _checkControl(args['timeControl'] as String?);
        // With fideModeDefault on, a new section without rating choices is
        // FIDE only.
        final fideOnly =
            args['fideRated'] == null &&
            args['unrated'] == null &&
            fideModeDefault &&
            fideFormats.contains(
              Format.values.byName((args['format'] ?? 'swiss') as String),
            );
        final section = Section(
          id: controller.newId(),
          name: name,
          players: ids,
          format: Format.values.byName(args['format'] as String),
          plannedRounds: args['plannedRounds'] as int,
          boardStart: args['boardStart'] as int,
          doubleGames: (args['doubleGames'] ?? false) as bool,
          ratingCeiling: (args['ratingCeiling'] ?? 0) as int,
          ratingFloor: (args['ratingFloor'] ?? 0) as int,
          timeControl: (args['timeControl'] ?? '') as String,
          startDate: ((args['startDate'] ?? '') as String).trim(),
          endDate: ((args['endDate'] ?? '') as String).trim(),
          sideGames: (args['sideGames'] ?? false) as bool,
          rrTable: (args['rrTable'] ?? '') as String,
          doubleCycle: (args['doubleCycle'] ?? false) as bool,
          homeTeam: (args['homeTeam'] ?? '') as String,
          accelerated: Acceleration.parse(
            (args['accelerated'] ?? '') as String,
          ),
          avoidTeammates: (args['avoidTeammates'] ?? false) as bool,
          // Bughouse is never US Chess rated.
          unrated:
              args['format'] == Format.bughouse.name ||
              ((args['unrated'] ?? fideOnly) as bool),
          variations: {
            for (final code in args['variations'] as Iterable? ?? const [])
              Variation.parse(code as String),
          },
          fideRated: (args['fideRated'] ?? fideOnly) as bool,
          fideRanking: (args['fideRanking'] ?? '') as String,
          pabPoints: (args['pabPoints'] ?? 2) as int,
          partners: [
            for (final p in args['partners'] as List? ?? const [])
              List<String>.from(p as Iterable),
          ],
          bracket: Bracket.fromJson(_bracketArg(args['bracket'], const {})),
        );
        final next = event.copy(sections: [...event.sections, section]);
        if (sectionProblem(next, section) case final problem?) {
          throw TournamentException(problem.message);
        }
        controller.change('Create ${section.name}', next);
        return {..._summary(), 'section': section.toJson()};
      case 'update_section':
        final current = _section(args['sectionId'] as String);
        if (args['timeControl'] != current.timeControl) {
          _checkControl(args['timeControl'] as String?);
        }
        final rounds = (args['plannedRounds'] ?? current.plannedRounds) as int;
        if (rounds < current.rounds.length) {
          throw TournamentException(
            '${current.rounds.length} rounds are already posted, so the section needs at least that many.',
          );
        }
        final name = ((args['name'] ?? current.name) as String).trim();
        if (name.isEmpty) throw const TournamentException('Name the section.');
        final accelerated = args['accelerated'] == null
            ? null
            : Acceleration.parse(args['accelerated'] as String);
        final rrTable = args['rrTable'] ?? current.rrTable,
            doubleCycle = args['doubleCycle'] ?? current.doubleCycle,
            homeTeam = (args['homeTeam'] ?? current.homeTeam).trim();
        if (current.rounds.isNotEmpty &&
            (rrTable != current.rrTable ||
                doubleCycle != current.doubleCycle ||
                homeTeam != current.homeTeam ||
                args['partners'] != null)) {
          throw const TournamentException(
            'Pairing format cannot change after rounds are posted.',
          );
        }
        if (fideSettingsChangeProblem(
              current,
              current.copy(
                fideRated: args['fideRated'] as bool?,
                accelerated: accelerated,
                pabPoints: args['pabPoints'] as int?,
              ),
            )
            case final problem?) {
          throw TournamentException(problem);
        }
        final bracket = args['bracket'] == null
            ? current.bracket
            : Bracket.fromJson(
                _bracketArg(args['bracket'], current.bracket.toJson()),
              );
        if (args['bracket'] != null) {
          if (bracket.problem case final problem?) {
            throw TournamentException(problem);
          }
          // As stored: naming the default where none was stored is a change.
          final now = bracket.toJson(), was = current.bracket.toJson();
          if (current.rounds.isNotEmpty &&
              (now['gamesPerMatch'] != was['gamesPerMatch'] ||
                  jsonEncode(now['seeds']) != jsonEncode(was['seeds']))) {
            throw const TournamentException(
              'Games per match and seeding are fixed once round 1 is posted.',
            );
          }
        }
        var prizes = args['prizes'] == null
            ? null
            : PrizeTable.fromJson({
                ...PrizeTable.fromJson(
                  Map<String, dynamic>.from(args['prizes'] as Map),
                ).toJson(),
                // A replaced prize table keeps the team awards.
                'teams': ?current.prizes.toJson()['teams'],
              });
        if (args['teamAwards'] case final Map<dynamic, dynamic> raw) {
          final settings = Map<String, dynamic>.from(raw);
          final off = settings['method'] == 'off';
          final awards = off
              ? null
              : TeamAwards.fromJson({
                  ...?TeamAwards.tryOf(current)?.toJson(),
                  ...settings,
                });
          prizes = withTeamAwards(
            current.copy(prizes: prizes ?? current.prizes),
            awards,
          ).prizes;
        }
        final byeRules = args['byeRules'] == null
            ? null
            : ByePolicy.fromJson(
                Map<String, dynamic>.from(args['byeRules'] as Map),
              );
        final next = current.copy(
          name: name,
          timeControl:
              (args['timeControl'] ?? current.timeControl).trim() as String?,
          startDate: (args['startDate'] as String?)?.trim(),
          endDate: (args['endDate'] as String?)?.trim(),
          plannedRounds: rounds,
          // Stating the rounds is what a section started by
          // a registration list was waiting for.
          roundsUnset: args['plannedRounds'] == null ? null : false,
          boardStart: (args['boardStart'] ?? current.boardStart) as int?,
          rrTable: rrTable as String?,
          doubleCycle: doubleCycle as bool?,
          homeTeam: homeTeam as String?,
          accelerated: accelerated,
          unrated:
              (current.format == Format.bughouse
                      ? true
                      : args['unrated'] ?? current.unrated)
                  as bool?,
          avoidTeammates:
              (args['avoidTeammates'] ?? current.avoidTeammates) as bool?,
          fideRated: (args['fideRated'] ?? current.fideRated) as bool?,
          fideRanking: (args['fideRanking'] ?? current.fideRanking) as String?,
          pabPoints: (args['pabPoints'] ?? current.pabPoints) as int?,
          variations: args['variations'] == null
              ? current.variations
              : {
                  for (final code in args['variations'] as Iterable)
                    Variation.parse(code as String),
                },
          prizes: prizes,
          bracket: bracket,
          doubleGames: current.format == Format.knockout
              ? knockoutGamesPerMatch(current.copy(bracket: bracket)) == 2
              : null,
          byeRules: byeRules,
          partners: args['partners'] == null
              ? current.partners
              : [
                  for (final p in args['partners'] as List)
                    List<String>.from(p as Iterable),
                ],
        );
        final edited = event.copy(
          sections: [
            for (final x in event.sections) x.id == current.id ? next : x,
          ],
        );
        // A problem the section already had does not hold up other edits.
        final problem = sectionProblem(edited, next);
        if (problem != null && problem != sectionProblem(event, current)) {
          throw TournamentException(problem.message);
        }
        controller.change(
          'Edit section ${current.name} via automation',
          edited,
        );
        return {..._summary(), 'section': _section(current.id).toJson()};
      case 'advance_knockout':
        _section(args['sectionId'] as String);
        controller.advanceKnockout(
          args['sectionId'] as String,
          args['board'] as int,
          args['playerId'] as String,
          reason: (args['reason'] ?? '') as String,
        );
        return {
          ..._summary(),
          'bracket': knockoutBracketLines(
            event,
            _section(args['sectionId'] as String),
          ),
        };
      case 'pair_side_game':
        final section = controller.addSideGame(
          args['white'] as String,
          args['black'] as String,
          sectionId: args['sectionId'] as String?,
        );
        return {..._summary(), 'sectionId': section};
      case 'add_section_entry':
        final entry = controller.addSectionEntry(
          args['playerId'] as String,
          args['sectionId'] as String,
        );
        return {..._summary(), 'entry': entry.toJson()};
      case 'draw_lots':
        controller.drawLots(
          args['sectionId'] as String,
          seed: args['seed'] as int?,
        );
        return {
          ..._summary(),
          'section': _section(args['sectionId'] as String).toJson(),
        };
      case 'set_partners':
        controller.setPartners(args['sectionId'] as String, [
          for (final p in args['partners'] as List)
            List<String>.from(p as Iterable),
        ]);
        return {
          ..._summary(),
          'section': _section(args['sectionId'] as String).toJson(),
        };
      case 'make_quads':
        controller.applyQuads(controller.quadPreview(), event.revision);
        return {
          ..._summary(),
          'sections': event.sections.map((s) => s.toJson()).toList(),
        };
      case 'make_holland':
        final ids = controller.makeHolland(
          groups: args['groups'] as int,
          qualifiers: args['qualifiers'] as int,
          unbalanced: (args['unbalanced'] ?? false) as bool,
          players: args['players'] == null
              ? null
              : List<String>.from(args['players'] as Iterable),
        );
        return {
          ..._summary(),
          'sections': [for (final id in ids) _section(id).toJson()],
        };
      case 'make_holland_final':
        final id = controller.makeHollandFinal(
          args['group'] as String,
          seed: args['seed'] as int?,
        );
        return {..._summary(), 'section': _section(id).toJson()};
      case 'move_players':
        // JSON object keys are text: round number → 0 or 1.
        final lateByes = <int, int>{};
        final missed = args['missedRoundByes'];
        if (missed != null) {
          const shape = TournamentException(
            'missedRoundByes maps a round number to 0 or 1.',
          );
          if (missed is! Map) throw shape;
          for (final MapEntry(:key, :value) in missed.entries) {
            final round = int.tryParse('$key');
            if (round == null || value is! int) throw shape;
            lateByes[round] = value;
          }
        }
        controller.movePlayers(
          List<String>.from(args['players'] as Iterable),
          args['sectionId'] as String,
          reason: (args['reason'] ?? '') as String,
          lateByes: lateByes,
          unpair: (args['unpair'] ?? false) as bool,
        );
      case 'unpair_round':
        controller.unpairRound(args['sectionId'] as String);
      case 'remove_players':
        controller.removePlayers(
          List<String>.from(args['players'] as Iterable),
        );
      case 'reserve_bye':
        controller.reserveBye(
          args['playerId'] as String,
          args['round'] as int,
          args['points'] as int,
          irrevocable: args['irrevocable'] as bool?,
        );
        // FIDE checklist VCL.17: a full-point bye is allowed but deprecated.
        if (args['points'] == 2 &&
            (event.sectionOf(args['playerId'] as String)?.fideRated ?? false)) {
          return {
            ..._summary(),
            'warning':
                'FIDE deprecates full-point byes; a half-point bye is the usual choice.',
          };
        }
      case 'cancel_bye':
        controller.cancelBye(
          args['playerId'] as String,
          args['round'] as int,
          irrevocable: args['irrevocable'] as bool?,
        );
      case 'hold_out_non_reporters':
        final boards = controller.holdOutNonReporters(
          args['sectionId'] as String,
          treatment: NonReporterTreatment.parse(args['treatment'] as String),
        );
        return {..._summary(), 'boards': boards};
      case 'log_ruling':
        final id = controller.logRuling(
          kind: args['kind'] as String,
          text: args['text'] as String,
          round: (args['round'] ?? 0) as int,
          section: (args['sectionId'] ?? '') as String,
          players: List<String>.from(args['players'] as Iterable? ?? const []),
          decidedBy: (args['decidedBy'] ?? '') as String,
          outcome: (args['outcome'] ?? '') as String,
        );
        return {..._summary(), 'rulingId': id};
      case 'propose_pairings':
        if (args['sectionId'] != null) _section(args['sectionId'] as String);
        final batch = await controller.propose(
          sectionId: args['sectionId'] as String?,
        );
        final id = controller.newId();
        _proposals.clear();
        _proposals[id] = batch;
        return {
          'proposalId': id,
          'revision': batch.revision,
          'rounds': batch.rounds.map((k, v) => MapEntry(k, v.toJson())),
          'issues': batch.issues,
        };
      case 'post_pairings':
        final batch = _proposals[args['proposalId']];
        if (batch == null) {
          throw const TournamentException(
            'Unknown proposal. Generate a new one.',
          );
        }
        controller.post(batch);
        _proposals.clear();
      case 'post_manual_round':
        _postManual(args);
      case 'record_ladder_game':
        final challengerWhite = args['challengerWhite'] ?? false;
        final gameId = controller.recordLadderGame(
          args['sectionId'] as String,
          args['challenger'] as String,
          args['defender'] as String,
          ChallengeResult.parse(
            args['result'] as String,
          ).outcome(challengerWhite: challengerWhite as bool),
          challengerWhite: challengerWhite,
          reason: (args['reason'] ?? '') as String,
        );
        return {
          ..._summary(),
          'gameId': gameId,
          'ladder': _section(args['sectionId'] as String).players,
        };
      case 'set_ladder_order':
        controller.setLadderOrder(
          args['sectionId'] as String,
          List<String>.from(args['players'] as Iterable),
          args['reason'] as String,
        );
        return {
          ..._summary(),
          'ladder': _section(args['sectionId'] as String).players,
        };
      case 'repair_round':
        final notes = controller.repairUnstarted(
          args['sectionId'] as String,
          List<String>.from(args['keep'] as Iterable),
          args['reason'] as String,
        );
        return {
          ..._summary(),
          'round': _section(args['sectionId'] as String).rounds.last.toJson(),
          'explanations': notes,
        };
      case 'start_round':
        controller.startRound(args['sectionId'] as String);
      case 'record_result':
        controller.recordResult(
          args['gameId'] as String,
          Outcome.values.byName(args['outcome'] as String),
          reason: (args['reason'] ?? '') as String,
        );
      case 'prize_report':
        if (args['sectionId'] != null) _section(args['sectionId'] as String);
        // As Awards counts them: a quad's rounds decided by withdrawals too.
        final e = controller.pairingEvent;
        return {
          'revision': event.revision,
          'sections': [
            for (final s in e.sections)
              if (args['sectionId'] == null || s.id == args['sectionId'])
                {
                  'id': s.id,
                  'name': s.name,
                  'prizes': s.prizes.toJson(),
                  ...allocatePrizes(e, s).toJson(),
                  if (allocateTeamPrizes(e, s) case final teams
                      when !teams.isEmpty)
                    'teamPrizes': teams.toJson(),
                },
          ],
        };
      case 'check_event':
        final sectionId = args['sectionId'] as String?;
        if (sectionId != null) _section(sectionId);
        final check = checkEvent(event, sectionId: sectionId);
        Json tally(Tally t) => {'count': t.count, 'of': t.of};
        return {
          'revision': event.revision,
          'scope': check.scope,
          'findings': [
            for (final f in check.findings)
              {
                'level': f.level.name,
                'message': f.message,
                if (f.sectionId.isNotEmpty) 'sectionId': f.sectionId,
                if (f.round > 0) 'round': f.round,
                if (f.players.isNotEmpty) 'players': f.players,
              },
          ],
          'checks': [
            for (final c in check.checks)
              {
                'title': c.title,
                'ran': c.ran,
                'verdict': c.verdict,
                'found': c.findings.length,
              },
          ],
          'pairingQuality': [
            for (final s in event.sections)
              if (sectionId == null || s.id == sectionId)
                if (pairingQuality(event, s) case final q?)
                  {
                    'sectionId': q.sectionId,
                    'name': q.name,
                    if (q.note.isNotEmpty) 'note': q.note,
                    'rounds': [
                      for (final r in q.rounds)
                        {
                          'round': r.round,
                          'boards': r.boards,
                          'sameScoreBoards': tally(r.sameScore),
                          'colorsDueReceived': tally(r.colorsDue),
                          'thirdSameColor': tally(r.thirdInRow),
                          'colorImbalance': tally(r.imbalance),
                          'repeatFloats': tally(r.repeatFloats),
                          'rematches': tally(r.rematches),
                          if (r.teammates case final t?)
                            'teammatesPaired': tally(t),
                          'requestsPaired': tally(r.requests),
                        },
                    ],
                  },
          ],
        };
      case 'standings':
        return {
          'revision': event.revision,
          'sections': [
            for (final s in event.sections)
              {
                'id': s.id,
                'name': s.name,
                'tiebreakOrder': [
                  for (final m in standingsTiebreaks(event, s))
                    {'code': m.code, 'label': m.label, 'rule': m.rule},
                ],
                'rows': _standingRows(event, s),
                // Scholastic team awards (10.2, 12.3.3, 31A1).
                if (TeamAwards.tryOf(s) case final awards?)
                  'teams': {
                    ...awards.toJson(),
                    'summary': awards.summary,
                    'tiebreakOrder': [
                      for (final m in teamTiebreakMethods)
                        {'code': m.code, 'label': m.label},
                      {
                        'code': TiebreakMethod.coinFlip.code,
                        'label': TiebreakMethod.coinFlip.label,
                      },
                    ],
                    'rows': [
                      for (final t in teamStandings(event, s, awards: awards))
                        t.toJson(),
                    ],
                  },
                if (s.format == Format.knockout) ...{
                  'placings': [
                    for (final (id, placing) in knockoutPlacings(event, s))
                      {'playerId': id, 'placing': placing},
                  ],
                  'bracket': knockoutBracketLines(event, s),
                },
              },
          ],
        };
      case 'rating_preflight':
        final all = ratingIssues(event, today: now());
        return {
          'revision': event.revision,
          'issues': [
            for (final i in all)
              if (i.blocking) i.message,
          ],
          'advice': [
            for (final i in all)
              if (!i.blocking) i.message,
          ],
        };
      case 'export_event':
        final selected = args['sectionId'] == null
            ? null
            : _section(args['sectionId'] as String);
        // A separate section package carries only that section's moves.
        final snapshot = selected == null
            ? event
            : event.copy(
                sections: [selected],
                transitions: [
                  for (final t in event.transitions)
                    if (t['target'] == selected.id ||
                        (t['players'] as List).any(selected.players.contains))
                      t,
                ],
              );
        final directory = Directory(_path(args['directory'] as String));
        if (FileSystemEntity.typeSync(directory.path) !=
            FileSystemEntityType.notFound) {
          throw const TournamentException(
            'Export directory already exists. Choose a new one.',
          );
        }
        final today = now();
        final issues = ratingPreflight(snapshot, today: today);
        final dbfs = issues.isEmpty
            ? ratingPackage(snapshot, today: today)
            : <String, List<int>>{};
        // FIDE-rated sections also get their TRF26 files when complete.
        final fideIssues = fideSections(snapshot).isEmpty
            ? const <String>[]
            : fidePreflight(snapshot);
        final trfs = fideSections(snapshot).isEmpty || fideIssues.isNotEmpty
            ? const <String, String>{}
            : fideReport(snapshot);
        final texts = {
          'event.json': const JsonEncoder.withIndent(
            '  ',
          ).convert(snapshot.toJson()),
          'standings.csv': standingsCsv(snapshot),
          'crosstable.txt': crosstable(snapshot),
          'wall_chart.txt': wallChart(snapshot),
          'preflight.json': jsonEncode({
            'issues': issues,
            'submitted': false,
            'sectionId': selected?.id,
            'sourceRevision': event.revision,
          }),
        };
        if (dbfs.isNotEmpty) {
          texts['manifest.json'] = const JsonEncoder.withIndent(
            '  ',
          ).convert(ratingManifest(snapshot, dbfs));
        }
        // Write into a hidden sibling and rename, so a failure part way never
        // leaves a half-written package under the requested name.
        createDirectoryDurably(p.dirname(directory.path));
        final staging = Directory(
          p.dirname(directory.path),
        ).createTempSync('.${p.basename(directory.path)}.partial-');
        try {
          for (final entry in texts.entries) {
            File(
              p.join(staging.path, entry.key),
            ).writeAsStringSync(entry.value, flush: true);
          }
          for (final entry in dbfs.entries) {
            File(
              p.join(staging.path, entry.key),
            ).writeAsBytesSync(entry.value, flush: true);
          }
          for (final entry in trfs.entries) {
            File(
              p.join(staging.path, entry.key),
            ).writeAsBytesSync(utf8.encode(entry.value), flush: true);
          }
          publishDirectory(staging.path, directory.path);
        } catch (_) {
          if (staging.existsSync()) staging.deleteSync(recursive: true);
          rethrow;
        }
        return {
          'directory': directory.path,
          'files': [...texts.keys, ...dbfs.keys, ...trfs.keys],
          'dbfIssues': issues,
          if (fideSections(snapshot).isNotEmpty) 'fideIssues': fideIssues,
          'advice': [
            for (final issue in ratingIssues(snapshot, today: today))
              if (!issue.blocking) issue.message,
          ],
        };
      case 'backup_event':
        final path = _path(args['path'] as String);
        if (p.extension(path) != '.meow') {
          throw const TournamentException('Use a .meow filename.');
        }
        final lost = controller.repository.backup(path);
        return {'path': path, ..._summary(), 'warning': ?lost};
      case 'undo':
        controller.undo(acceptLosses: (args['acceptLosses'] ?? false) as bool);
      case 'redo':
        controller.redo(acceptLosses: (args['acceptLosses'] ?? false) as bool);
    }
    return _summary();
  }

  /// The stored bracket with [arg]'s settings applied; `rounds` is kept.
  static Json _bracketArg(Object? arg, Json current) => arg == null
      ? current
      : {
          ...current,
          ...Map<String, dynamic>.from(arg as Map),
          if (current['rounds'] != null) 'rounds': current['rounds'],
        };

  Section _section(String id) =>
      event.sections.where((s) => s.id == id).firstOrNull ??
      (throw TournamentException('No section has the ID "$id".'));

  void _postManual(Json args) {
    final s = _section(args['sectionId'] as String);
    final reason = (args['reason'] as String).trim();
    if (reason.isEmpty) {
      throw const TournamentException('Explain the manual pairing.');
    }
    if (s.rounds.any((r) => !r.complete)) {
      throw TournamentException(
        'Complete round ${s.rounds.firstWhere((r) => !r.complete).number} of ${s.name} before posting the next one.',
      );
    }
    if (s.rounds.length >= s.plannedRounds) {
      throw TournamentException(
        'All ${s.plannedRounds} planned rounds of ${s.name} are posted. Raise the planned rounds with update_section first.',
      );
    }
    final games = (args['games'] as List)
        .map(
          (g) => Game(
            id: controller.newId(),
            white: g['white'] as String,
            black: g['black'] as String,
            board: g['board'] as int,
            leg: (g['leg'] ?? 1) as int,
          ),
        )
        .toList();
    final byes = (args['byes'] as List)
        .map(
          (b) => ByeAward(
            b['player'] as String,
            b['points'] as int,
            b['reason'] as String,
            allocated: (b['allocated'] ?? false) as bool,
          ),
        )
        .toList();
    // A full-point bye is worth both games of a double round.
    final fullPoint = s.doubleGames ? 4 : 2;
    for (final bye in byes) {
      if (bye.points > fullPoint) {
        throw TournamentException(
          'A bye in ${s.name} is worth 0 to $fullPoint half-points.',
        );
      }
    }
    final participants = {
      ...games.expand((g) => [g.white, g.black]),
      ...byes.map((b) => b.player),
    };
    if (participants.any((id) => !s.players.contains(id)) ||
        s.players.any(
          (id) => !event.player(id).withdrawn && !participants.contains(id),
        )) {
      throw const TournamentException(
        'Include every active section player with a game or an explicit bye; use only section members.',
      );
    }
    for (final game in games) {
      if (!s.doubleGames && game.leg != 1) {
        throw const TournamentException('Single-game sections have one leg.');
      }
      if (s.doubleGames &&
          games
                  .where(
                    (g) =>
                        g.board == game.board &&
                        g.leg == 3 - game.leg &&
                        g.white == game.black &&
                        g.black == game.white,
                  )
                  .length !=
              1) {
        throw const TournamentException(
          'Double-game pairings require two legs on the same board with colors reversed.',
        );
      }
    }
    controller.post(
      PairingBatch(event.revision, {
        s.id: Round(
          number: s.rounds.length + 1,
          games: games,
          byes: byes,
          policy: 'td-manual',
          note: reason,
        ),
      }, {}),
    );
  }
}

extension on FileSystemEntityType {
  bool get isDirectoryOrFile =>
      this == FileSystemEntityType.directory ||
      this == FileSystemEntityType.file ||
      this == FileSystemEntityType.link;
}

void _validate(dynamic value, Json schema, String at) {
  void fail(String detail) => throw TournamentException('$at: $detail');
  final type = schema['type'];
  if (type == 'object') {
    if (value is! Map<String, dynamic>) fail('expected an object');
    final map = value as Json;
    // A map with free keys (round number → value) states one value schema.
    if (schema['additionalProperties'] case final Json each) {
      for (final key in map.keys) {
        _validate(map[key], each, '$at.$key');
      }
      return;
    }
    final properties = schema['properties'] as Json;
    for (final required in schema['required'] as List) {
      if (!map.containsKey(required)) fail('missing $required');
    }
    for (final key in map.keys) {
      if (!properties.containsKey(key)) fail('unknown field $key');
      _validate(map[key], properties[key] as Json, '$at.$key');
    }
  } else if (type == 'array') {
    if (value is! List) fail('expected an array');
    for (final (i, element) in (value as List).indexed) {
      _validate(element, schema['items'] as Json, '$at[$i]');
    }
  } else {
    if ((type == 'string' && value is! String) ||
        (type == 'integer' && value is! int) ||
        (type == 'boolean' && value is! bool)) {
      fail('expected $type');
    }
    if (schema.containsKey('enum') &&
        !(schema['enum'] as List).contains(value)) {
      fail(
        'invalid choice ${jsonEncode(value)}; choose one of '
        '${(schema['enum'] as List).map(jsonEncode).join(', ')}',
      );
    }
    final (low, high) = (schema['minimum'] as num?, schema['maximum'] as num?);
    if (value is int &&
        ((low != null && value < low) || (high != null && value > high))) {
      fail(
        high == null
            ? 'must be $low or more'
            : low == null
            ? 'must be $high or less'
            : 'must be between $low and $high',
      );
    }
  }
}

/// Tool failures stay in tools/call content, not JSON-RPC protocol errors.
Json toolFailure(Object error) => {
  'isError': true,
  'content': [
    {'type': 'text', 'text': plainMessage(error)},
  ],
};

/// A section's standings as every list in the app gives them.
List<Json> _standingRows(Event event, Section s) {
  final numbers = pairingNumbers(event, s);
  return [
    for (final row in standings(event, s))
      {
        'playerId': row.player.id,
        'pairingNumber': numbers[row.player.id],
        'name': row.player.name,
        'points': row.points,
        'rank': row.rank,
        'place': row.place,
        'tiebreaks': [
          for (final t in row.tiebreaks)
            {
              'code': t.code,
              'value': t.value,
              'unit': t.method.unit.name,
              'number': t.number,
              'text': t.text,
            },
        ],
        'played': row.played,
      },
  ];
}
