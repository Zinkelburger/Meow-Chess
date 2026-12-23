import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:uuid/uuid.dart';
import '../domain/membership.dart';
import '../domain/model.dart';
import '../domain/us_chess.dart';

class ImportRow {
  const ImportRow(
    this.line,
    this.raw,
    this.player,
    this.error, {
    this.section = '',
    this.warnings = const [],
  });
  final int line;
  final String raw;

  /// Null only when the row names nobody ([error] says so).
  final Player? player;
  final String? error;

  /// What the row said that could not be kept, such as an ID that is not
  /// eight digits. The player is imported without that field.
  final List<String> warnings;

  /// The section the registration names, as written; empty for none.
  final String section;
}

enum RosterField {
  name,
  firstName,
  lastName,
  rating,
  memberId,
  club,
  team,
  state,
  section,
  expiration,
  byes,
  registrationNote,
}

/// Decoded cells are kept as strings so IDs retain their leading zeroes.
class RosterTable {
  /// Reads [source] as the import window does: split on [delimiter], or on
  /// the separator [detectSeparator] finds (none for a single column or a
  /// one-column "Last, First" list), with `"` quoting cells.
  factory RosterTable(String source, {String? delimiter}) {
    final separator = delimiter ?? detectSeparator(source);
    return RosterTable.split(source, separators: {?separator});
  }

  /// Cells that are already separated, such as a web page's table; each row
  /// is reported on its own line.
  RosterTable.cells(List<List<String>> rows)
    : this._(rows, [for (var i = 1; i <= rows.length; i++) i]);

  RosterTable._(this.rows, this.lines);

  /// Splits [source] the way a spreadsheet's text import does: any of
  /// [separators] ends a cell, [quote] (null for none) wraps cells that
  /// contain separators or line breaks, and [merge] treats a run of
  /// separators as one.
  factory RosterTable.split(
    String source, {
    required Set<String> separators,
    String? quote = '"',
    bool merge = false,
  }) {
    final split = _splitDelimited(
      source,
      separators: separators,
      quote: quote,
      merge: merge,
    );
    return RosterTable._(split.rows, split.lines);
  }

  final List<List<dynamic>> rows;

  /// The file line on which each of [rows] starts. A quoted cell may span
  /// lines, so this is not always the record number.
  final List<int> lines;

  int get columnCount =>
      rows.fold(0, (n, row) => row.length > n ? row.length : n);

  static const aliases = {
    RosterField.name: ['name', 'player', 'playername', 'fullname'],
    RosterField.firstName: ['first', 'firstname', 'givenname'],
    RosterField.lastName: ['last', 'lastname', 'surname', 'familyname'],
    RosterField.memberId: ['id', 'uscf', 'uscfid', 'uschessid', 'memberid'],
    RosterField.rating: ['rating', 'rtg', 'uscfrating', 'pairingrating'],
    RosterField.club: ['club'],
    RosterField.team: ['team', 'teamname', 'mixeddoubles'],
    RosterField.state: ['state', 'st'],
    RosterField.section: ['section', 'sectionname', 'division'],
    RosterField.expiration: [
      'exp',
      'exps',
      'expires',
      'expiry',
      'expiration',
      'expirationdate',
      'expirydate',
      'expdate',
      'dateexpires',
      'membershipexpires',
      'membershipexpiration',
      'memberexpires',
      'memexp',
      'uscfexp',
      'uscfexpires',
      'uscfexpiration',
      'uschessexp',
      'uschessexpires',
      'uschessexpiration',
    ],
    // Boylston labels its free-form registration note column "Byes", so a
    // web page's is kept as text ([interpret]'s `readByes`).
    RosterField.byes: [
      'bye',
      'byes',
      'byeround',
      'byerounds',
      'requestedbye',
      'requestedbyes',
      'byerequest',
      'byerequests',
    ],
    RosterField.registrationNote: [
      'note',
      'notes',
      'registrationnote',
      'registrationnotes',
    ],
  };

  /// A heading as [aliases] write it: "Bye round(s)" is `byerounds`.
  static String _headerKey(Object? cell) =>
      '$cell'.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  Map<RosterField, int> get headerColumns {
    if (rows.isEmpty) return {};
    final header = rows.first.map(_headerKey).toList();
    return {
      for (final field in RosterField.values)
        if (header.indexWhere(aliases[field]!.contains) case final index
            when index >= 0)
          field: index,
    };
  }

  bool get suggestsHeader => headerColumns.isNotEmpty;

  Map<RosterField, int> suggestColumns(bool hasHeader) => hasHeader
      ? headerColumns
      : {
          if (columnCount > 0) RosterField.name: 0,
          if (columnCount > 1) RosterField.memberId: 1,
          if (columnCount > 2) RosterField.rating: 2,
        };

  /// With [readByes], a cell of the byes column that plainly names rounds
  /// gives the player half-point byes in them, a lone number too when the
  /// column is headed Bye rounds; any other is kept as a note that says what
  /// it is. Without it the cell is the note, word for word.
  List<ImportRow> interpret({
    required bool hasHeader,
    required Map<RosterField, int> columns,
    bool readByes = true,
  }) {
    final result = <ImportRow>[];
    final byesAt = columns[RosterField.byes] ?? -1;
    final loneRound =
        hasHeader &&
        byesAt >= 0 &&
        byesAt < rows.first.length &&
        const {
          'byeround',
          'byerounds',
        }.contains(_headerKey(rows.first[byesAt]));
    for (var index = hasHeader ? 1 : 0; index < rows.length; index++) {
      final row = rows[index];
      if (row.every((v) => v.toString().trim().isEmpty)) continue;
      String value(RosterField field) {
        final index = columns[field] ?? -1;
        return index >= 0 && index < row.length
            ? row[index].toString().trim()
            : '';
      }

      final name = columns.containsKey(RosterField.name)
          ? value(RosterField.name)
          : '${value(RosterField.firstName)} ${value(RosterField.lastName)}'
                .trim();
      final warnings = <String>[];
      final rating = rosterRating(value(RosterField.rating));
      if (rating == null) {
        warnings.add(
          'Rating "${value(RosterField.rating)}" is not a number; imported as unrated',
        );
      }
      final member = rosterMemberId(value(RosterField.memberId));
      if (member == null) {
        warnings.add(
          'US Chess ID "${value(RosterField.memberId)}" is not eight digits; imported without an ID',
        );
      }
      final stated = value(RosterField.state);
      final state = stated.isEmpty ? '' : stateCodeOf(stated);
      if (state == null) {
        warnings.add('State "$stated" is not a state; left blank');
      }
      final expires = value(RosterField.expiration);
      final expiration = parseMembershipDate(expires);
      if (expiration == null) {
        warnings.add(
          'Membership expiration "$expires" is not a date; left unchecked',
        );
      }
      final statedByes = value(RosterField.byes);
      final byeRounds = readByes
          ? parseByeRounds(statedByes, loneRound: loneRound)
          : null;
      final byeNote = !readByes
          ? statedByes
          : byeRounds != null && byeRounds.isEmpty
          ? ''
          : 'Byes: $statedByes';
      final note = [
        value(RosterField.registrationNote),
        byeNote,
      ].where((t) => t.isNotEmpty).join(' · ');
      // Only a row that names nobody cannot be imported.
      final error = name.isEmpty ? 'Missing name' : null;
      final raw = Csv().encode([row]);
      result.add(
        ImportRow(
          lines[index],
          raw,
          error != null
              ? null
              : Player(
                  id: const Uuid().v4(),
                  name: name,
                  memberId: member ?? '',
                  rating: rating ?? 0,
                  club: value(RosterField.club),
                  team: value(RosterField.team),
                  state: state ?? '',
                  byes: {for (final r in byeRounds ?? const <int>[]) r: 1},
                  registrationNote: note,
                  // A note that was only the byes just given is dealt with.
                  noteHandled:
                      (byeRounds?.isNotEmpty ?? false) && note == byeNote
                      ? note
                      : '',
                  membershipEvidence: statedMembership(
                    member ?? '',
                    expiration ?? '',
                    provider: membershipFromList,
                  ),
                  source: raw,
                ),
          error,
          section: value(RosterField.section),
          warnings: error == null ? warnings : const [],
        ),
      );
    }
    return result;
  }
}

const _noValue = {
  '',
  '-',
  '--',
  '—',
  '?',
  'n/a',
  'na',
  'none',
  'new',
  'pending',
  'tbd',
  'unknown',
};

/// The rating a registration list states, without its decoration: `1500P12`,
/// `1500P`, `1234/5`, `1500.0` and `1500*` are 1500-odd; `Unr.`, `UNR`,
/// `NR`, `New`, `-`, `n/a` and blank are unrated (0). Null when the text is
/// not a rating at all.
int? rosterRating(String text) {
  final t = text.trim().toLowerCase();
  if (_noValue.contains(t) ||
      const {'unr', 'unr.', 'unrated', 'nr', 'u', 'un'}.contains(t)) {
    return 0;
  }
  // The number, then a provisional game count (P12, /5), decimals, a
  // star, or a provisional or unofficial marker.
  final m = RegExp(
    r'^\(?(\d{1,4})(?:\.\d*)?\)?\s*(?:p\s*\d*|/\s*\d+|\*+|\?)?$',
  ).firstMatch(t);
  final rating = m == null ? null : int.parse(m[1]!);
  return rating == null || rating > 4000 ? null : rating;
}

/// The rounds a registration list asks for byes in, when it plainly says
/// rounds: `R3`, `Rd 3 & 5`, `Round 1`, or several numbers, as in `3, 5`.
/// Empty for none. Null for anything else: a lone `3` may be round 3 or
/// three byes, unless [loneRound] says the list asks for rounds, and words
/// need reading.
List<int>? parseByeRounds(String text, {bool loneRound = false}) {
  final t = text.trim().toLowerCase();
  if (const {'', '-', '--', '—', '0', 'no', 'none', 'n/a', 'na'}.contains(t)) {
    return const [];
  }
  if (!RegExp(
    r'^(?:(?:r|rd|rds|round|rounds)\.?\s*)?\d{1,2}'
    r'(?:(?:\s*(?:[,;/&+]|and)\s*|\s+)(?:(?:r|rd|rds|round|rounds)\.?\s*)?\d{1,2})*$',
  ).hasMatch(t)) {
    return null;
  }
  final rounds = [
    for (final m in RegExp(r'\d+').allMatches(t)) int.parse(m[0]!),
  ];
  for (final (i, r) in rounds.indexed) {
    if (r < 1 || r > 32 || (i > 0 && r <= rounds[i - 1])) return null;
  }
  return rounds.length == 1 && !loneRound && !t.startsWith('r') ? null : rounds;
}

/// The US Chess ID a registration list states: eight digits (a spreadsheet
/// may have added `.0`), or empty for none (`NEW`, `pending`, `none`, `-`,
/// `0`). Null when the text is something else, such as seven digits.
String? rosterMemberId(String text) {
  final t = text.trim().toLowerCase().replaceAll(RegExp(r'\s'), '');
  if (_noValue.contains(t) || RegExp(r'^0+(\.0+)?$').hasMatch(t)) return '';
  final m = RegExp(r'^#?(\d{8})(?:\.0+)?$').firstMatch(t);
  return m?[1];
}

/// Who was imported with something left out, by name, for the import
/// summary: "without a US Chess ID: Ann Lee, Bo Diaz · as unrated: Cy Park".
/// Empty when every row was read whole.
String importWarningSummary(Iterable<ImportRow> rows) {
  final groups = <String, List<String>>{};
  for (final r in rows) {
    final p = r.player;
    if (p == null) continue;
    for (final w in r.warnings) {
      final label = w.startsWith('US Chess ID')
          ? 'without a US Chess ID (not eight digits)'
          : w.startsWith('Rating')
          ? 'as unrated (rating not a number)'
          : w.startsWith('Membership')
          ? 'without a membership date'
          : 'without a state';
      (groups[label] ??= []).add(p.name);
    }
  }
  return [
    for (final MapEntry(key: label, value: names) in groups.entries)
      'imported $label: ${names.join('; ')}',
  ].join(' · ');
}

List<ImportRow> parseRoster(
  String source, {
  String? delimiter,
  bool? hasHeader,
  Map<RosterField, int>? columns,
}) {
  final table = RosterTable(source, delimiter: delimiter);
  final header = hasHeader ?? table.suggestsHeader;
  return table.interpret(
    hasHeader: header,
    columns: columns ?? table.suggestColumns(header),
  );
}

/// Cells of delimited text. See [RosterTable.split].
List<List<String>> splitDelimited(
  String source, {
  required Set<String> separators,
  String? quote = '"',
  bool merge = false,
}) => _splitDelimited(
  source,
  separators: separators,
  quote: quote,
  merge: merge,
).rows;

/// Cells of delimited text and the file line each row starts on.
({List<List<String>> rows, List<int> lines}) _splitDelimited(
  String source, {
  required Set<String> separators,
  required String? quote,
  required bool merge,
}) {
  final rows = <List<String>>[];
  final lines = <int>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false, cellStarted = false;
  var line = 1, rowStart = 1;
  void endCell() {
    row.add(cell.toString());
    cell.clear();
    cellStarted = false;
  }

  void endRow() {
    endCell();
    rows.add(row);
    lines.add(rowStart);
    row = <String>[];
  }

  final chars = source.split('');
  for (var i = 0; i < chars.length; i++) {
    final ch = chars[i];
    // A byte-order mark is invisible: one may remain from a file pasted or
    // concatenated after another.
    if (ch == '\uFEFF') continue;
    if (quoted) {
      if (ch == quote) {
        if (i + 1 < chars.length && chars[i + 1] == quote) {
          cell.write(ch);
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
        if (ch == '\n' ||
            (ch == '\r' && chars.elementAtOrNull(i + 1) != '\n')) {
          line++;
        }
      }
    } else if (quote != null && ch == quote && !cellStarted) {
      // `a, "b, c"`: spaces before an opening quote are padding.
      cell.clear();
      quoted = cellStarted = true;
    } else if (separators.contains(ch)) {
      endCell();
      if (merge) {
        while (i + 1 < chars.length && separators.contains(chars[i + 1])) {
          i++;
        }
      }
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < chars.length && chars[i + 1] == '\n') i++;
      endRow();
      rowStart = ++line;
    } else {
      cell.write(ch);
      if (ch != ' ' && ch != '\t') cellStarted = true;
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return (rows: rows, lines: lines);
}

/// The separator a text file most likely uses: the candidate that appears
/// the same number of times on the most lines. Null for a single column.
/// A one-column "Last, First" list is not comma-separated.
String? detectSeparator(String source, {String? quote = '"'}) {
  const candidates = ['\t', ',', ';', '|'];
  final lines = _sampleLines(source);
  if (_looksLikeLastFirst(source, quote)) return null;
  String? best;
  var bestScore = 0;
  for (final candidate in candidates) {
    final counts = <int>[];
    for (final line in lines) {
      var n = 0, inQuotes = false;
      for (final ch in line.split('')) {
        if (ch == quote) {
          inQuotes = !inQuotes;
        } else if (ch == candidate && !inQuotes) {
          n++;
        }
      }
      counts.add(n);
    }
    final tally = <int, int>{};
    for (final n in counts.where((n) => n > 0)) {
      tally[n] = (tally[n] ?? 0) + 1;
    }
    if (tally.isEmpty) continue;
    // Lines that agree on the count, weighted slightly by how many cells.
    final agree = tally.values.reduce((a, b) => a > b ? a : b);
    final score = agree * 100 + counts.fold(0, (a, b) => a + b).clamp(0, 99);
    if (score > bestScore) {
      best = candidate;
      bestScore = score;
    }
  }
  return best;
}

List<String> _sampleLines(String source) => source
    .replaceAll('\uFEFF', '')
    .split(RegExp(r'\r\n|\r|\n'))
    .where((l) => l.trim().isNotEmpty)
    .take(20)
    .toList();

/// Every line is `Last, First`: one comma followed by a space, with given
/// names after it. Spreadsheets do not pad the commas they write, and a second
/// column of IDs, ratings or state codes does not look like a given name.
bool _looksLikeLastFirst(String source, String? quote) {
  bool heading(String cell) => RosterTable.aliases.values.any(
    (names) => names.contains(
      cell.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ''),
    ),
  );
  var lines = _sampleLines(source);
  // A single "Name" heading may sit above the list.
  if (lines.isNotEmpty && heading(lines.first)) lines = lines.sublist(1);
  if (lines.isEmpty) return false;
  final given = RegExp(r"^\p{Lu}[\p{L}\p{M}.'’\- ]*$", unicode: true);
  for (final line in lines) {
    if (line.contains(RegExp(r'[\t;|]')) ||
        (quote != null && line.contains(quote))) {
      return false;
    }
    final parts = line.split(',');
    if (parts.length != 2 || !parts[1].startsWith(' ')) return false;
    final last = parts[0].trim(), first = parts[1].trim();
    // "Last, First" as column headings names two columns.
    if (last.isEmpty ||
        last.contains(RegExp(r'\d')) ||
        !given.hasMatch(first) ||
        RegExp(r'^[A-Z]{2}$').hasMatch(first) ||
        (heading(last) && heading(first))) {
      return false;
    }
  }
  return true;
}

/// Text of a roster file in the encoding a spreadsheet most likely saved it
/// with. A byte-order mark decides first (Excel's "Unicode Text" is UTF-16
/// with one), then [charset] when the source declares one; otherwise the
/// bytes are read as UTF-8, or as Windows-1252 if they are not valid UTF-8
/// (Excel's "CSV" on Windows).
String decodeRosterText(List<int> bytes, {String? charset}) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return _utf8OrWindows1252(bytes.sublist(3));
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes, 2, littleEndian: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes, 2, littleEndian: false);
  }
  switch (charset?.trim().toLowerCase().replaceAll(
    RegExp('^["\']|["\']\$'),
    '',
  )) {
    case 'utf-16le' || 'utf-16':
      return _utf16(bytes, 0, littleEndian: true);
    case 'utf-16be':
      return _utf16(bytes, 0, littleEndian: false);
    // Browsers read every Latin-1 label as Windows-1252, its superset.
    case 'windows-1252' ||
        'cp1252' ||
        'x-cp1252' ||
        'iso-8859-1' ||
        'iso8859-1' ||
        'latin1' ||
        'l1' ||
        'us-ascii' ||
        'ascii':
      return _windows1252(bytes);
  }
  return _utf8OrWindows1252(bytes);
}

String _utf8OrWindows1252(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _windows1252(bytes);
  }
}

String _utf16(List<int> bytes, int start, {required bool littleEndian}) {
  final units = <int>[
    for (var i = start; i + 1 < bytes.length; i += 2)
      littleEndian
          ? bytes[i] | bytes[i + 1] << 8
          : bytes[i] << 8 | bytes[i + 1],
  ];
  // An odd final byte cannot be a character.
  if ((bytes.length - start).isOdd) units.add(0xFFFD);
  return String.fromCharCodes(units);
}

/// Windows-1252 differs from Latin-1 only in 0x80–0x9F; its five unassigned
/// bytes keep their Latin-1 control characters, as browsers decode them.
String _windows1252(List<int> bytes) => String.fromCharCodes([
  for (final b in bytes)
    b >= 0x80 && b <= 0x9F ? _windows1252High[b - 0x80] : b,
]);

const _windows1252High = [
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, //
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, //
];
