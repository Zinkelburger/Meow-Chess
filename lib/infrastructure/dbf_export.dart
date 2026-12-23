import '../version.dart';
export '../version.dart' show appVersion;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../domain/membership.dart';
import '../domain/model.dart';
import '../domain/us_chess.dart';
import 'publish_file.dart';
import '../domain/pairing.dart';
import '../domain/round_facts.dart';

class DbfField {
  const DbfField(this.name, this.width, {this.type = 'C'});
  final String name, type;
  final int width;
}

/// dBASE III, strict ASCII, left-justified character fields per 2C's 2025 correction.
Uint8List encodeDbf(
  List<DbfField> fields,
  List<Map<String, String>> records,
  DateTime date,
) {
  final header = 32 + fields.length * 32 + 1,
      record = 1 + fields.fold<int>(0, (n, f) => n + f.width);
  if (header > 65535 || record > 65535) {
    throw const TournamentException('DBF field limits exceeded.');
  }
  if (date.year < 1900 || date.year > 2155) {
    throw const TournamentException('DBF dates must fall in 1900–2155.');
  }
  final bytes = Uint8List(header + records.length * record + 1);
  final view = ByteData.sublistView(bytes);
  bytes[0] = 3;
  bytes[1] = date.year - 1900;
  bytes[2] = date.month;
  bytes[3] = date.day;
  view.setUint32(4, records.length, Endian.little);
  view.setUint16(8, header, Endian.little);
  view.setUint16(10, record, Endian.little);
  for (final (i, f) in fields.indexed) {
    if (f.name.length > 10 || f.width < 1 || f.width > 255) {
      throw const TournamentException('Invalid DBF schema.');
    }
    final at = 32 + i * 32;
    bytes.setRange(at, at + f.name.length, ascii.encode(f.name));
    bytes[at + 11] = f.type.codeUnitAt(0);
    bytes[at + 16] = f.width;
  }
  bytes[header - 1] = 13;
  for (final (i, row) in records.indexed) {
    var offset = header + i * record;
    bytes[offset++] = 32;
    for (final f in fields) {
      final value = row[f.name] ?? '';
      if (value.length > f.width ||
          value.codeUnits.any((c) => c < 32 || c > 126)) {
        throw TournamentException(
          '${f.name}: "$value" needs an ASCII export alias within ${f.width} characters. Nothing was truncated.',
        );
      }
      bytes.setRange(
        offset,
        offset + f.width,
        ascii.encode(value.padRight(f.width)),
      );
      offset += f.width;
    }
  }
  bytes.last = 26;
  return bytes;
}

String _list(Iterable<String> names) {
  final all = names.toList();
  return all.length <= 6
      ? all.join('; ')
      : '${all.take(5).join('; ')}; and ${all.length - 5} more';
}

/// Why [value] cannot go in a [width]-character text field, or null.
String? _textProblem(String value, int width) {
  final text = reportText(value);
  if (text == null) return 'uses characters with no plain-letter spelling';
  if (text.isEmpty) return 'is empty';
  final bad = unsafeCharacter(text);
  if (bad != null) return 'contains $bad, which the report leaves out';
  if (text.length > width) {
    return 'is ${text.length} characters; US Chess allows $width';
  }
  return null;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

enum ReportDestination { event, report, player, players, section, results }

class ReportRepair {
  const ReportRepair(this.label, this.destination, {this.id, this.field});
  final String label;
  final ReportDestination destination;
  final String? id, field;
}

class ReportIssue {
  const ReportIssue(
    this.message,
    this.repairs, {
    this.blocking = true,
    this.holdsRating = false,
  });
  final String message;
  final List<ReportRepair> repairs;

  /// False for advice US Chess does not require: the report can still be
  /// created, but the TD may want to act on it.
  final bool blocking;

  /// The report can be created, but US Chess will not rate it until this is
  /// settled: a membership that has lapsed, or that nobody has checked.
  final bool holdsRating;
}

/// One result cell before pairing numbers are assigned.
class _Cell {
  const _Cell(this.code, [this.opponent, this.white = false]);

  /// The 2C result letter.
  final String code;

  /// The opponent's entry, for a played game only: forfeits, byes and
  /// unplayed rounds name nobody.
  final String? opponent;
  final bool white;
  bool get played => opponent != null;

  /// How much a cell says, for merging a re-entry with the entry it
  /// replaced: a played game, then a forfeit, then a bye, then nothing.
  int get weight => played
      ? 3
      : code == 'X' || code == 'F'
      ? 2
      : code == 'U'
      ? 0
      : 1;
}

/// One detail record: a player's results in one reported section. A
/// re-entry merged with the entry it replaced holds both in [entries].
class _Row {
  _Row(this.entries, this.player, this.cells);
  final List<String> entries;
  final Player player;
  final List<_Cell> cells;
  bool get played => cells.any((c) => c.played);
}

/// A section as the report sees it: the rows it sends and its result columns.
class _Reported {
  _Reported(this.section, this.rows, this.columns);
  final Section section;
  final List<_Row> rows;

  /// Result columns per record: the section's rounds as reported.
  final int columns;
  bool get played => rows.any((r) => r.played);

  /// Pairing numbers by entry: the row's place in the detail file.
  late final Map<String, int> numbers = {
    for (final (i, row) in rows.indexed)
      for (final id in row.entries) id: i + 1,
  };
}

/// What the report holds and what it leaves out, worked out once for the
/// preflight, the files and the manifest.
class _Report {
  /// Sections in the files, in event order; their place is `S_SEC_NUM`.
  final sections = <_Reported>[];

  /// Sections with players that have no played game and none in progress.
  final leftOut = <Section>[];

  /// Findings that come from building the rows.
  final issues = <ReportIssue>[];

  /// Whether any rated section has a played game.
  bool anyPlayed = false;
}

/// Rule 5C1: a knockout's tie-break games are played at another time control
/// (rapid, blitz) or at time odds (armageddon), so they are not rated with
/// the section's own games.
bool _isTieBreak(Section s, Round r) =>
    s.format == Format.knockout &&
    r.games.isNotEmpty &&
    r.games.every((g) => g.leg > (s.doubleGames ? 2 : 1));

/// The games of one round that the report sends as separate rounds.
List<int> _legs(Section s) => s.doubleGames ? const [1, 2] : const [1];

/// The rounds of [s] the report sends, tie-break postings left out.
Iterable<Round> _reportedRoundsOf(Section s) =>
    s.rounds.where((r) => !_isTieBreak(s, r));

/// Rounds as reported: each game of a double-game round is reported as its
/// own round, as US Chess rates them (Rated Friday Night Blitz 202604280273:
/// six double rounds were rated as 12 rounds). A knockout's tie-break
/// postings are not reported.
int reportedRounds(Section s) => _reportedRoundsOf(s).length * _legs(s).length;

/// A section is over when its planned rounds have results. One whose players
/// all moved on (a combined section) is over when its posted rounds are.
bool _over(Section s) =>
    s.players.isEmpty ? s.rounds.every((r) => r.complete) : s.finished;

String _controlKey(Event e, Section s) {
  final text = s.effectiveTimeControl(e);
  try {
    return TimeControl.parse(text).uscfText;
  } on TournamentException {
    return text.trim();
  }
}

/// Builds the report rows. Every game is reported in the section where it
/// was played, with two exceptions that keep one set of rounds: when all its
/// players have since moved together into another section with the same
/// time control (combined sections), the game is reported there in the same
/// round; and a re-entry's rows merge with the entry it replaced. A player
/// who left a section keeps a row there for the games played in it.
///
/// Built once per event: an Event never changes, and the Export page, the
/// preflight, the files and the manifest all ask for the same one, several
/// times per frame on a large event.
_Report _report(Event e) {
  if (identical(e, _lastReported)) return _lastReport!;
  final report = _build(e);
  _lastReported = e;
  _lastReport = report;
  return report;
}

Event? _lastReported;
_Report? _lastReport;

_Report _build(Event stored) {
  final report = _Report();
  // A quad's schedule is known before any of it is saved: its games still to
  // be played hold the report back, and a withdrawal's forfeits are settled.
  // A quad whose schedule cannot be completed as it stands is [stuck], unless
  // nobody is left to play it.
  final stuck = <String>{};
  final e = stored.copy(
    sections: [
      for (final s in stored.sections)
        if (hasFixedQuadSchedule(s))
          () {
            final (:rounds, :issue) = projectQuad(stored, s);
            if (issue != null &&
                s.players.any((id) => !stored.player(id).withdrawn)) {
              stuck.add(s.id);
            }
            return s.copy(rounds: rounds);
          }()
        else
          s,
    ],
  );
  final players = {for (final p in e.players) p.id: p};
  final rated = [
    for (final s in e.sections)
      if (!s.unrated) s,
  ];
  final current = {
    for (final s in e.sections)
      for (final id in s.players) id: s,
  };
  final moved = {
    for (final t in e.transitions)
      if ((t['effectiveRound'] as int) > 1)
        for (final id in t['players'] as List) id as String,
  };
  final control = {for (final s in rated) s.id: _controlKey(e, s)};

  bool names(Round r, Iterable<String> ids) =>
      r.games.any((g) => ids.contains(g.white) || ids.contains(g.black)) ||
      r.byes.any((b) => ids.contains(b.player));

  // Where a game or bye of [ids] in round [r] of [s] is reported.
  Section home(Section s, Round r, List<String> ids) {
    final t = current[ids.first];
    if (t == null || t.id == s.id || t.unrated) return s;
    if (ids.any((id) => current[id]?.id != t.id || !moved.contains(id))) {
      return s;
    }
    if (t.doubleGames != s.doubleGames ||
        control[t.id] != control[s.id] ||
        r.number > t.rounds.length) {
      return s;
    }
    final there = t.rounds[r.number - 1];
    return _isTieBreak(t, there) || names(there, ids) ? s : t;
  }

  // Section → entry → round/leg → cell, and the byes that score.
  final cells = <String, Map<String, Map<String, _Cell>>>{};
  final byes = <String, Map<String, Map<int, int>>>{};
  final stray = <String>{};
  for (final s in rated) {
    final members = s.players.toSet();
    void check(Round r, String id) {
      if (!members.contains(id) &&
          !moved.contains(id) &&
          stray.add('${s.id}/${r.number}')) {
        report.issues.add(
          ReportIssue(
            'Section ${s.name}, round ${r.number} includes a player who is no longer in the section.',
            const [],
          ),
        );
      }
    }

    for (final r in _reportedRoundsOf(s)) {
      for (final g in r.games) {
        check(r, g.white);
        check(r, g.black);
        if (!_legs(s).contains(g.leg)) continue;
        final at = home(s, r, [g.white, g.black]).id;
        void put(String id, bool white) {
          final points = white ? g.outcome.whiteScore : g.outcome.blackScore;
          ((cells[at] ??= {})[id] ??=
              {})['${r.number}/${g.leg}'] = g.outcome.played
              ? _Cell(
                  switch (points) {
                    2 => 'W',
                    1 => 'D',
                    _ => 'L',
                  },
                  white ? g.black : g.white,
                  white,
                )
              : _Cell(points == 2 ? 'X' : 'F');
        }

        put(g.white, true);
        put(g.black, false);
      }
      for (final b in r.byes) {
        check(r, b.player);
        // A zero-point bye is an unplayed round wherever it is reported.
        if (b.points <= 0) continue;
        final at = home(s, r, [b.player]).id;
        ((byes[at] ??= {})[b.player] ??= {})[r.number] = b.points;
      }
    }
  }

  final candidates = <_Reported>[];
  for (final s in rated) {
    final mine = cells[s.id] ?? const {}, awards = byes[s.id] ?? const {};
    // Current players by pairing number, then those who played here and left.
    final entries = [
      ...pairingNumbers(e, s).keys,
      for (final id in {...mine.keys, ...awards.keys})
        if (!s.players.contains(id) && players.containsKey(id)) id,
    ];
    if (entries.isEmpty) continue;
    final legs = _legs(s);
    final rounds = _reportedRoundsOf(s).toList();
    List<_Cell> cellsOf(String id) {
      final out = <_Cell>[];
      for (final r in rounds) {
        // A bye is split across the round's games: 4 → B B, 2 → H H.
        var rest = awards[id]?[r.number];
        for (final (i, leg) in legs.indexed) {
          int? share;
          if (rest != null) {
            final left = legs.length - i;
            share = ((rest + left - 1) ~/ left).clamp(0, 2);
            rest -= share;
          }
          out.add(
            mine[id]?['${r.number}/$leg'] ??
                _Cell(switch (share) {
                  2 => 'B',
                  1 => 'H',
                  _ => 'U',
                }),
          );
        }
      }
      return out;
    }

    // Rule 28S: a re-entry with the same US Chess ID is the same member.
    // Its row merges with the entry it replaced, each round keeping the
    // game over the other entry's bye, unless both played a game in the
    // same round; then both rows are sent.
    //
    // An entry is merged only into one already built, so every entry is
    // built before its re-entries, whatever the roster order: the one it
    // replaced may have left the section and so be listed after it. The rows
    // then go back into roster order, each where its first entry stands.
    final position = {for (final (i, id) in entries.indexed) id: i};
    int depth(String id) {
      var n = 0;
      final seen = {id};
      for (
        var up = players[id]!.reentryOf;
        up.isNotEmpty && seen.add(up) && players[up] != null;
        up = players[up]!.reentryOf
      ) {
        n++;
      }
      return n;
    }

    final depths = {for (final id in entries) id: depth(id)};
    final built = [...entries]
      ..sort((a, b) {
        final byDepth = depths[a]!.compareTo(depths[b]!);
        return byDepth != 0 ? byDepth : position[a]!.compareTo(position[b]!);
      });
    final rows = <_Row>[];
    final rowOf = <String, _Row>{};
    for (final id in built) {
      final p = players[id]!;
      final row = _Row([id], p, cellsOf(id));
      _Row? earlier;
      final seen = {id};
      for (
        var up = p.reentryOf;
        up.isNotEmpty && seen.add(up) && players[up] != null;
        up = players[up]!.reentryOf
      ) {
        if (rowOf[up] != null &&
            isMemberId(p.memberId) &&
            players[up]!.memberId == p.memberId) {
          earlier = rowOf[up];
          break;
        }
      }
      if (earlier == null) {
        rows.add(row);
        rowOf[id] = row;
        continue;
      }
      final overlap = [
        for (var i = 0; i < row.cells.length; i++)
          if (row.cells[i].played && earlier.cells[i].played) i,
      ];
      if (overlap.isNotEmpty) {
        rows.add(row);
        rowOf[id] = row;
        report.issues.add(
          ReportIssue(
            '${s.name}: ${p.name} re-entered while the earlier entry was still playing (both have results in the same round), so the report sends two records with US Chess ID ${p.memberId}. US Chess may ask about the duplicate; explain the re-entry when uploading.',
            [ReportRepair('Edit ${p.name}', ReportDestination.player, id: id)],
            blocking: false,
          ),
        );
        continue;
      }
      final merged = _Row(
        [...earlier.entries, id],
        p,
        [
          for (var i = 0; i < row.cells.length; i++)
            row.cells[i].weight >= earlier.cells[i].weight
                ? row.cells[i]
                : earlier.cells[i],
        ],
      );
      rows[rows.indexOf(earlier)] = merged;
      for (final entry in merged.entries) {
        rowOf[entry] = merged;
      }
    }
    int first(_Row row) =>
        row.entries.map((id) => position[id]!).reduce((a, b) => a < b ? a : b);
    rows.sort((a, b) => first(a).compareTo(first(b)));
    candidates.add(_Reported(s, rows, rounds.length * legs.length));
  }

  report.anyPlayed = candidates.any((c) => c.played);
  for (final c in candidates) {
    final s = c.section;
    // Nothing was played and nothing is waiting for a result: once another
    // section has games, this one has nothing to send.
    if (report.anyPlayed &&
        !c.played &&
        !stuck.contains(s.id) &&
        s.rounds.every((r) => r.complete)) {
      report.leftOut.add(s);
      report.issues.add(
        ReportIssue(
          'Section ${s.name} has no played games, so it is left out of the report.',
          [
            ReportRepair(
              'Go to ${s.name} results',
              ReportDestination.results,
              id: s.id,
            ),
          ],
          blocking: false,
        ),
      );
      continue;
    }
    // A finished section's player who never played and has no US Chess ID
    // (a no-show who never joined) has nothing to rate.
    if (report.anyPlayed && _over(s)) {
      final absent = [
        for (final row in c.rows)
          if (!row.played && !isMemberId(row.player.memberId)) row,
      ];
      if (absent.isNotEmpty) {
        c.rows.removeWhere(absent.contains);
        report.issues.add(
          ReportIssue(
            '${s.name}: ${_list(absent.map((r) => r.player.name))} played no games and ${absent.length == 1 ? 'has' : 'have'} no US Chess ID; left out of the report.',
            [
              for (final row in absent)
                ReportRepair(
                  'Edit ${row.player.name}',
                  ReportDestination.player,
                  id: row.entries.last,
                  field: 'memberId',
                ),
            ],
            blocking: false,
          ),
        );
      }
    }
    report.sections.add(c);
  }
  return report;
}

/// Sections that appear in the report: every rated section with entrants
/// (bughouse is never US Chess rated), except one with no played game once
/// another section has games.
List<Section> reportedSections(Event e) => [
  for (final r in _report(e).sections) r.section,
];

/// The problems that stop a rating report from being created.
List<String> ratingPreflight(Event e, {DateTime? today}) => [
  for (final issue in ratingIssues(e, today: today))
    if (issue.blocking) issue.message,
];

/// Everything that would make the rating report wrong, unreadable, or likely
/// to be refused. Each entry says what to change. Without a blocking entry
/// the files can be created. Field rules follow the 2C format
/// (research/local/uscf-fileformat.txt) and rating categories follow rule 5C
/// (research/local/uscf-rules-2026.txt).
List<ReportIssue> ratingIssues(Event e, {DateTime? today}) =>
    _issues(e, _report(e), today);

List<ReportIssue> _issues(Event e, _Report built, DateTime? today) {
  final issues = <ReportIssue>[];
  void add(
    String message, {
    List<ReportRepair> repairs = const [],
    bool blocking = true,
    bool holdsRating = false,
  }) => issues.add(
    ReportIssue(message, repairs, blocking: blocking, holdsRating: holdsRating),
  );
  ReportRepair event(String field) =>
      ReportRepair('Edit event details', ReportDestination.event, field: field);
  ReportRepair report(String field) => ReportRepair(
    'Edit report details',
    ReportDestination.report,
    field: field,
  );
  ReportRepair player(_Row row, String field) => ReportRepair(
    'Edit ${row.player.name}',
    ReportDestination.player,
    id: row.entries.last,
    field: field,
  );
  ReportRepair results(Section s) => ReportRepair(
    'Go to ${s.name} results',
    ReportDestination.results,
    id: s.id,
  );
  void check(String? problem, String message, {ReportRepair? repair}) {
    if (problem != null) {
      add(
        message.replaceFirst('{}', problem),
        repairs: repair == null ? [] : [repair],
      );
    }
  }

  final reported = built.sections;
  final sections = [for (final r in reported) r.section];
  if (e.practice) add('Practice copies cannot produce rating reports.');
  if (sections.isEmpty) {
    add(
      'Create sections and add players first.',
      repairs: [const ReportRepair('Go to Players', ReportDestination.players)],
    );
  }
  for (final s in e.sections.where((s) => s.unrated && s.players.isNotEmpty)) {
    add(
      '${s.name}: ${s.format == Format.bughouse
          ? 'Bughouse'
          : s.fideRated
          ? 'FIDE-only'
          : 'Unrated'} section left out of the report.',
      blocking: false,
    );
  }
  // Before any game is played every section still has its rounds to play.
  final waiting = built.anyPlayed
      ? sections.where((s) => !_over(s)).toList()
      : sections;
  if (waiting.isNotEmpty) {
    add(
      'Complete all scheduled rounds and results.',
      repairs: [for (final s in waiting) results(s)],
    );
  }

  // Event details.
  check(
    _textProblem(e.name, 35),
    'Event name {}. Change it in Event details.',
    repair: event('name'),
  );
  if (!isMemberId(e.tdId)) {
    add(
      'Enter the chief TD\'s eight-digit US Chess ID in Event details.',
      repairs: [event('td')],
    );
  }
  if (e.assistantTdId.isNotEmpty && !isMemberId(e.assistantTdId)) {
    add(
      'The assistant chief TD\'s US Chess ID has eight digits. Correct it in Event details.',
      repairs: [event('atd')],
    );
  }
  if (otherTdProblem(e.otherTdIds) case final problem?) {
    add('$problem Correct it in Event details.', repairs: [event('otherTds')]);
  }
  if (!isAffiliateId(e.affiliateId)) {
    add(
      'Enter the affiliate ID in Event details: the letter A and seven digits, like A6012345.',
      repairs: [event('affiliate')],
    );
  }
  final now = _day(today ?? DateTime.now());
  if (!isEventDate(e.date) ||
      (e.endDate.isNotEmpty &&
          (!isEventDate(e.endDate) || e.endDate.compareTo(e.date) < 0))) {
    add(
      'Check the event dates in Event details: the last day cannot come before the first.',
      repairs: [event('date')],
    );
  } else if (e.lastDate.compareTo(now) > 0) {
    add(
      'The event ends after today (${e.lastDate}). Check the dates in Event details.',
      repairs: [event('date')],
    );
  } else if (e.date.compareTo('2000-01-01') < 0) {
    add(
      'Check the event date in Event details (${e.date}).',
      repairs: [event('date')],
    );
  } else {
    for (final s in sections) {
      final first = s.firstDay(e), last = s.lastDay(e);
      if (last.compareTo(first) < 0 ||
          first.compareTo(e.date) < 0 ||
          last.compareTo(e.lastDate) > 0) {
        add(
          'Check the dates of section ${s.name} ($first to $last): they must be in order and within the event (${e.date} to ${e.lastDate}).',
          repairs: [
            ReportRepair(
              'Edit ${s.name}',
              ReportDestination.section,
              id: s.id,
              field: 'startDate',
            ),
          ],
        );
      }
    }
  }

  // Time controls: one entry per distinct control, naming the sections that
  // use it, so an inherited event control is reported once.
  final byControl = <String, List<Section>>{};
  for (final s in sections) {
    byControl.putIfAbsent(s.effectiveTimeControl(e), () => []).add(s);
  }
  if (sections.isEmpty) byControl[e.timeControl] = [];
  for (final MapEntry(key: control, value: users) in byControl.entries) {
    final inherited = users.where((s) => s.timeControl.isEmpty).toList();
    final repairs = [
      if (users.isEmpty || inherited.isNotEmpty) event('time'),
      for (final s in users.where((s) => s.timeControl.isNotEmpty))
        ReportRepair(
          'Edit ${s.name}',
          ReportDestination.section,
          id: s.id,
          field: 'timeControl',
        ),
    ];
    final where = users.isEmpty || users.length == sections.length
        ? ''
        : ' (${_list(users.map((s) => s.name))})';
    try {
      final tc = TimeControl.parse(control);
      if (tc.category == null) {
        add(
          'Time control $control$where is not ratable: rule 5C needs at least five minutes in total, and five in the first control above G/10.',
          repairs: repairs,
        );
      } else if (tc.reported.assumedDelay) {
        // Rule 5E2: with no delay or increment stated the standard delay
        // applies, and it counts toward the rating category.
        add(
          '${control.trim()}$where has no delay or increment stated; reported as ${tc.uscfText}, ${tc.category!.label}. Type d0 after the time control if the games had no delay.',
          repairs: repairs,
          blocking: false,
        );
      }
      if (tc.uscfText.length > 40) {
        add(
          'Time control $control$where is too long for the report. Simplify it in Event or Section settings.',
          repairs: repairs,
        );
      }
    } on TournamentException catch (error) {
      add(
        '${error.message}$where Change it in Event or Section settings.',
        repairs: repairs,
      );
    }
  }

  // Where it was held, and the event type.
  check(
    _textProblem(e.city, 21),
    'City {}. Enter it under Event details.',
    repair: event('city'),
  );
  if (!usStates.contains(e.state)) {
    add(
      'Enter the two-letter state where the event was held under Event details.',
      repairs: [event('state')],
    );
  }
  if (!isZipCode(e.zip)) {
    add(
      'Enter the ZIP code (12345 or 12345-6789) under Event details.',
      repairs: [event('zip')],
    );
  }
  if (!sectionLevels.containsKey(e.level)) {
    add(
      'Choose the event type under Report details.',
      repairs: [report('level')],
    );
  }

  // Sections.
  if (sections.length > 99) {
    add('US Chess reports allow at most 99 sections.');
  }
  for (final r in reported) {
    final s = r.section;
    check(
      _textProblem(s.name, 30),
      'Section name "${s.name}" {}. Rename the section.',
      repair: ReportRepair(
        'Edit ${s.name}',
        ReportDestination.section,
        id: s.id,
        field: 'name',
      ),
    );
    if (r.rows.length < 2) {
      add(
        'Section ${s.name} needs at least two players to be rated.',
        repairs: [
          ReportRepair(
            'Go to ${s.name} players',
            ReportDestination.players,
            id: s.id,
          ),
        ],
      );
    }
    if (r.columns > 32 || r.rows.length > 9999) {
      add(
        'Section ${s.name} exceeds 32 reported rounds (double-game rounds count twice) or 9999 players.',
      );
    }
    for (final round in _reportedRoundsOf(s)) {
      if (round.games.any((g) => !_legs(s).contains(g.leg))) {
        add(
          'Section ${s.name}, round ${round.number} has a game without a leg.',
        );
      }
    }
    // Rule 5C1: tie-break games are played at another time control or at
    // time odds, so they cannot be rated with the section's own games.
    final tieBreaks = [
      for (final round in s.rounds)
        if (_isTieBreak(s, round))
          ...round.games.where((g) => g.outcome.played),
    ];
    if (tieBreaks.isNotEmpty) {
      final kind = s.bracket.tiebreak;
      add(
        '${s.name}: ${tieBreaks.length} ${kind != KnockoutTiebreak.none ? '${kind.code} ' : ''}tie-break ${tieBreaks.length == 1 ? 'game is' : 'games are'} not in the report. ${kind == KnockoutTiebreak.armageddon ? 'Armageddon games are played at time odds, which US Chess does not rate (rule 5C1).' : 'They were played at a different time control from the section\'s ${s.effectiveTimeControl(e)}, so US Chess rates them as their own section: add that section in the US Chess portal after uploading if they should be rated.'}',
        repairs: [results(s)],
        blocking: false,
      );
    }
  }
  issues.addAll(built.issues);

  // Players.
  final entrants = [
    for (final r in reported)
      for (final row in r.rows) (r.section, row),
  ];
  final noId = [
    for (final (_, row) in entrants)
      if (!isMemberId(row.player.memberId)) row,
  ];
  if (noId.isNotEmpty) {
    add(
      'US Chess ID missing or invalid for ${_list(noId.map((r) => r.player.name))}. Every player needs one to be rated.',
      repairs: [for (final row in noId) player(row, 'memberId')],
    );
  }
  // One member ID belongs to one person: their entries in different
  // sections and their re-entries (rule 28S) share it.
  final byId = <String, List<_Row>>{};
  for (final (_, row) in entrants) {
    if (isMemberId(row.player.memberId)) {
      byId.putIfAbsent(row.player.memberId, () => []).add(row);
    }
  }
  for (final MapEntry(key: id, value: same) in byId.entries) {
    final people = {
      for (final row in same)
        () {
          final root = reentryRoot(e, row.player);
          final person = root.memberId == id ? root : row.player;
          return person.personId ?? person.id;
        }(),
    };
    if (people.length > 1) {
      add(
        'US Chess ID $id is entered for ${_list(same.map((r) => r.player.name))}.',
        repairs: [for (final row in same) player(row, 'memberId')],
      );
    }
  }
  // US Chess FAQ on rated matches: "If two players play two or more games,
  // the section is automatically considered a match" and "any section with
  // only two players and more than one game will be flagged if not coded
  // as a match". Advice, not a blocker: the report is still valid.
  for (final s in sections) {
    final games = s.rounds.expand((r) => r.games).toList();
    final meetings = <String, List<Game>>{};
    for (final g in games) {
      final pair = [g.white, g.black]..sort();
      meetings.putIfAbsent(pair.join('/'), () => []).add(g);
    }
    for (final MapEntry(value: same) in meetings.entries) {
      final wholeSection = s.players.length == 2 && games.length >= 2;
      if (same.length < 2 || !(wholeSection || s.sideGames)) continue;
      final a = e.player(same.first.white), b = e.player(same.first.black);
      final gap = (a.rating - b.rating).abs();
      final eligibility = a.rating == 0 || b.rating == 0
          ? ' ${a.rating == 0 ? a.name : b.name} has no published rating, so US Chess may not rate the match; ask them to review it.'
          : gap > 400
          ? ' Their published ratings are $gap points apart, more than the 400 the FAQ allows; ask US Chess to review it.'
          : '';
      add(
        '${s.name}: ${a.name} and ${b.name} play each other ${same.length} games${wholeSection ? ' and nobody else' : ''}. US Chess rates that as a match (FAQ: a two-player section with two or more games is a match). Mark it as a match when uploading. Both players need established ratings within 400 points, and the rating change is capped at 50 points per match, 100 in 180 days and 200 in three years.$eligibility',
        repairs: [results(s)],
        blocking: false,
      );
    }
  }
  final noState = [
    for (final (_, row) in entrants)
      if (row.player.state.isEmpty) row,
  ];
  if (noState.isNotEmpty) {
    // US Chess accepts a blank D_STATE and keeps the state on the member
    // record (accepted in six of seven Boylston reports), so this is advice.
    add(
      'State missing for ${_list(noState.map((r) => r.player.name))}. US Chess accepts the report without it; to include it, look them up by US Chess ID, enter it in the player panel, or use the button below.',
      repairs: [for (final row in noState) player(row, 'state')],
      blocking: false,
    );
  }
  // MUIR checks every player's membership on the event's last day, so a
  // lapse found by the last membership check is worth fixing first.
  final lapsed = <String, _Row>{};
  final lapses = <String>[];
  for (final (_, row) in entrants) {
    final lapse = membershipLapse(row.player, e.lastDate);
    if (lapse != null &&
        lapsed.putIfAbsent(row.player.memberId, () => row) == row) {
      lapses.add('${row.player.name} ($lapse)');
    }
  }
  if (lapses.isNotEmpty) {
    add(
      'Membership not current on ${e.lastDate} for ${_list(lapses)}, by the dates on file. US Chess does not rate a section until every player\'s membership covers the event: renew it with US Chess, then check membership again.',
      repairs: [for (final row in lapsed.values) player(row, 'memberExpires')],
      blocking: false,
      holdsRating: true,
    );
  }
  final unchecked = <String, _Row>{
    for (final (_, row) in entrants)
      if (membershipUnchecked(row.player)) row.player.memberId: row,
  };
  if (unchecked.isNotEmpty) {
    add(
      'Membership not checked for ${_list(unchecked.values.map((r) => r.player.name))}. An expired membership holds up the rating of the whole section: choose Refresh from US Chess on Players, or enter the expiration date on the player card.',
      repairs: [
        for (final row in unchecked.values.take(6))
          player(row, 'memberExpires'),
      ],
      blocking: false,
      holdsRating: true,
    );
  }
  // Chapter 10 (2B, 15B): an online event is rated under the online
  // categories and never dual-rated; the 2C file carries no online marker.
  if (e.online) {
    bool dual(Section s) {
      try {
        return TimeControl.parse(s.effectiveTimeControl(e)).category ==
            RatingCategory.dual;
      } on TournamentException {
        return false;
      }
    }

    add(
      'Online event: US Chess rates it under the online rating categories (Online Regular, Quick or Blitz), never dual-rated, and the 2C files have no online marker. Say so when uploading; the manifest and submission notes record it.'
      '${sections.any(dual) ? ' A section here classifies as Dual, which is not available online (Chapter 10, 2B).' : ''}',
      repairs: [event('online')],
      blocking: false,
    );
  }
  for (final (_, row) in entrants) {
    final p = row.player;
    if (p.state.length > 2) {
      add(
        '${p.name}: state "${p.state}" is longer than the two letters the report allows. Correct it in the player panel.',
        repairs: [player(row, 'state')],
      );
    }
    check(
      reportNameProblem(playerReportName(p)),
      '${p.name}: name {}. Set "Name on rating report" in the player panel.',
      repair: player(row, 'reportName'),
    );
  }
  return issues;
}

Map<String, Uint8List> ratingPackage(Event e, {DateTime? today}) {
  final built = _report(e);
  final issues = [
    for (final issue in _issues(e, built, today))
      if (issue.blocking) issue.message,
  ];
  if (issues.isNotEmpty) throw TournamentException(issues.join('\n'));
  final begin = e.date.replaceAll('-', ''),
      end = e.lastDate.replaceAll('-', '');
  // Every field is character type, as in every report US Chess has accepted
  // from SwissSys (including the four dates the 2C text calls Date). Event
  // IDs stay blank, as SwissSys sends them, so nothing is mistaken for an
  // event number US Chess assigned.
  const headerFields = [
    DbfField('H_FORMAT', 5),
    DbfField('H_PROGRAM', 10),
    DbfField('H_EVENT_ID', 12),
    DbfField('H_NAME', 35),
    DbfField('H_TOT_SECT', 2),
    DbfField('H_BEG_DATE', 8),
    DbfField('H_END_DATE', 8),
    DbfField('H_AFF_ID', 8),
    DbfField('H_CITY', 21),
    DbfField('H_STATE', 2),
    DbfField('H_ZIPCODE', 10),
    DbfField('H_COUNTRY', 21),
    DbfField('H_SENDCROS', 1),
    DbfField('H_CTD_ID', 8),
    DbfField('H_ATD_ID', 8),
    // Match US Chess 2C exactly: a 255-byte character field, not a memo.
    DbfField('H_OTHER_TD', 255),
  ];
  const sectionFields = [
    DbfField('S_EVENT_ID', 12),
    DbfField('S_SEC_NUM', 2),
    DbfField('S_SEC_NAME', 30),
    DbfField('S_R_SYSTEM', 1),
    DbfField('S_TIMECTL', 40),
    DbfField('S_CTD_ID', 8),
    DbfField('S_ATD_ID', 8),
    DbfField('S_TRN_TYPE', 1),
    DbfField('S_TOT_RNDS', 2),
    DbfField('S_LST_PAIR', 4),
    DbfField('S_BEG_DATE', 8),
    DbfField('S_END_DATE', 8),
    DbfField('S_SCH_LVL', 1),
    DbfField('S_GR_PRIX', 1),
    DbfField('S_GP_PTS', 3),
    DbfField('S_FIDE', 1),
  ];
  // One physical detail schema serves every section. SwissSys's supplied
  // mixed-section 2C files use the maximum count and U0 for unused columns.
  final rounds = built.sections
      .map((r) => r.columns)
      .reduce((a, b) => a > b ? a : b);
  String column(int n) => 'D_RND${n.toString().padLeft(2, '0')}';
  final detailFields = [
    const DbfField('D_EVENT_ID', 12),
    const DbfField('D_SEC_NUM', 2),
    const DbfField('D_PAIR_NUM', 4),
    const DbfField('D_MEM_ID', 8),
    const DbfField('D_NAME', 30),
    const DbfField('D_STATE', 2),
    const DbfField('D_RATING', 4),
    for (var i = 1; i <= rounds; i++) DbfField(column(i), 7),
  ];
  final sectionRows = <Map<String, String>>[],
      detailRows = <Map<String, String>>[];
  for (final (i, r) in built.sections.indexed) {
    final s = r.section;
    final tc = TimeControl.parse(s.effectiveTimeControl(e));
    final number = '${i + 1}';
    sectionRows.add({
      'S_SEC_NUM': number,
      'S_SEC_NAME': reportText(s.name)!,
      'S_R_SYSTEM': tc.category!.reportSystemCode,
      'S_TIMECTL': tc.uscfText,
      'S_CTD_ID': e.tdId,
      'S_ATD_ID': e.assistantTdId,
      // Quads and round robins go out as SwissSys sends them, which US Chess
      // rated as round robins (March Quads 202603070523): type R, the number
      // of rounds played, and chronological cells naming each opponent.
      // Double-game rounds are reported as two single-game Swiss rounds.
      'S_TRN_TYPE': hasFixedSchedule(s) && !s.doubleGames ? 'R' : 'S',
      'S_TOT_RNDS': '${r.columns}',
      'S_LST_PAIR': '${r.rows.length}',
      'S_BEG_DATE': s.firstDay(e).replaceAll('-', ''),
      'S_END_DATE': s.lastDay(e).replaceAll('-', ''),
      'S_SCH_LVL': e.level,
      'S_GR_PRIX': 'N',
      'S_GP_PTS': '0',
      // The section's "FIDE Rated" box: US Chess forwards it to FIDE.
      'S_FIDE': s.fideRated ? 'Y' : 'N',
    });
    for (final (j, row) in r.rows.indexed) {
      final player = row.player;
      detailRows.add({
        'D_SEC_NUM': number,
        'D_PAIR_NUM': '${j + 1}',
        'D_MEM_ID': player.memberId,
        'D_NAME': playerReportName(player)!,
        'D_STATE': player.state,
        'D_RATING': '${player.rating}',
        for (var n = 1; n <= rounds; n++)
          column(n): n <= row.cells.length
              ? switch (row.cells[n - 1]) {
                  final c when c.played =>
                    '${c.code}${r.numbers[c.opponent]}${c.white ? 'W' : 'B'}',
                  final c => '${c.code}0',
                }
              : 'U0',
      });
    }
  }
  final date = DateTime.parse(e.lastDate);
  return {
    'THEXPORT.DBF': encodeDbf(headerFields, [
      {
        'H_FORMAT': '2C',
        'H_PROGRAM': 'MEOW $appVersion',
        'H_NAME': reportText(e.name)!,
        'H_TOT_SECT': '${built.sections.length}',
        'H_BEG_DATE': begin,
        'H_END_DATE': end,
        'H_AFF_ID': e.affiliateId,
        'H_CITY': reportText(e.city)!,
        'H_STATE': e.state,
        'H_ZIPCODE': e.zip,
        'H_COUNTRY': 'USA',
        'H_SENDCROS': 'N',
        'H_CTD_ID': e.tdId,
        'H_ATD_ID': e.assistantTdId,
        'H_OTHER_TD': otherTdList(e.otherTdIds).join(','),
      },
    ], date),
    'TSEXPORT.DBF': encodeDbf(sectionFields, sectionRows, date),
    'TDEXPORT.DBF': encodeDbf(detailFields, detailRows, date),
  };
}

/// What the rating package contains, saved beside the DBFs by every export.
Map<String, dynamic> ratingManifest(Event e, Map<String, List<int>> files) {
  final built = _report(e);
  final controls = [
    for (final r in built.sections)
      (r, TimeControl.parse(r.section.effectiveTimeControl(e))),
  ];
  String? shared(String Function(TimeControl) value) {
    final all = controls.map((x) => value(x.$2)).toSet();
    return all.length == 1 ? all.single : null;
  }

  return {
    'eventId': e.id,
    'revision': e.revision,
    'schema': '2C-2025-character-correction',
    'status': 'UNVERIFIED — TD/provider validation required before submission',
    'ratingSystem': shared((tc) => tc.category!.reportSystemCode),
    'timeControl': shared((tc) => tc.uscfText),
    'online': e.online,
    'sections': [
      for (final (r, tc) in controls)
        {
          'name': r.section.name,
          'ratingSystem': tc.category!.reportSystemCode,
          'category': tc.category!.name,
          'timeControl': tc.uscfText,
          'reportedRounds': r.columns,
        },
    ],
    if (built.leftOut.isNotEmpty)
      'sectionsLeftOut': [for (final s in built.leftOut) s.name],
    'files': files.map((k, v) => MapEntry(k, v.length)),
  };
}

/// Writes the package into a new folder under [parent]. [now] is the clock the
/// event dates are checked against (an event cannot end after today).
Future<String> writeRatingPackage(
  Event e,
  String parent, {
  DateTime Function() now = DateTime.now,
}) async {
  final files = ratingPackage(e, today: now());
  // OS-created unique directories keep simultaneous exports from sharing
  // staging files, even on clocks with coarse timestamp resolution.
  final root = Directory(parent);
  createDirectoryDurably(root.path);
  final staging = await root.createTemp('.meow-r${e.revision}.partial-');
  final suffix = p.basename(staging.path).split('.partial-').last;
  final name = 'meow-r${e.revision}-$suffix';
  try {
    for (final entry in files.entries) {
      await File(
        p.join(staging.path, entry.key),
      ).writeAsBytes(entry.value, flush: true);
    }
    await File(p.join(staging.path, 'manifest.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert(ratingManifest(e, files)),
      flush: true,
    );
    final target = p.join(parent, name);
    publishDirectory(staging.path, target);
    return target;
  } catch (_) {
    if (await staging.exists()) await staging.delete(recursive: true);
    rethrow;
  }
}

/// The package as one .zip with its manifest, for the browser version, which
/// downloads files instead of writing folders.
List<int> ratingPackageZip(Event e, {DateTime Function() now = DateTime.now}) {
  final files = ratingPackage(e, today: now());
  final archive = Archive();
  for (final entry in files.entries) {
    archive.add(ArchiveFile.bytes(entry.key, entry.value));
  }
  archive.add(
    ArchiveFile.string(
      'manifest.json',
      const JsonEncoder.withIndent('  ').convert(ratingManifest(e, files)),
    ),
  );
  return ZipEncoder().encodeBytes(archive);
}
