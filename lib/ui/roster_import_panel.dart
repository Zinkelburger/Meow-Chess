import 'package:flutter/material.dart';

import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../infrastructure/roster_import.dart';
import '../domain/eligibility.dart';
import '../domain/model.dart';
import '../domain/section_placement.dart';
import 'membership_style.dart';
import 'select.dart';
import 'theme.dart';

/// Lines of [rows] that importing into [roster] would leave out: those
/// matching someone already in the event, and those repeating an earlier
/// row of the same file.
({Set<int> inEvent, Set<int> repeated}) skippedLines(
  Iterable<Player> roster,
  List<ImportRow> rows,
) {
  final fresh = newEntries(roster, [for (final r in rows) ?r.player]).toSet();
  final inEvent = <int>{}, repeated = <int>{};
  for (final r in rows) {
    final p = r.player;
    if (p == null || fresh.contains(p)) continue;
    (newEntries(roster, [p]).isEmpty ? inEvent : repeated).add(r.line);
  }
  return (inEvent: inEvent, repeated: repeated);
}

/// Where the Section column puts the rows that would be imported.
SectionPlan importSectionPlan(Event event, List<ImportRow> rows) {
  final (:inEvent, :repeated) = skippedLines(event.players, rows);
  return planSections(event, {
    for (final r in rows)
      if (r.player case final p?
          when !inEvent.contains(r.line) && !repeated.contains(r.line))
        p.id: r.section,
  });
}

/// A row the TD should glance at before importing: it names nobody, or a
/// field of it could not be kept.
bool _needsLook(ImportRow r) => r.error != null || r.warnings.isNotEmpty;

/// Commits the same interpreted rows that were reviewed in the preview.
/// A section the Section column starts waits for its rounds in Set up.
String importRosterRows(TournamentController c, List<ImportRow> rows) {
  final valid = rows.where((r) => r.player != null).toList();
  if (valid.isEmpty) {
    throw const TournamentException('No players found.');
  }
  final (:inEvent, :repeated) = skippedLines(c.event!.players, rows);
  final byes = [
    for (final r in valid)
      if (r.player!.byes.isNotEmpty &&
          !inEvent.contains(r.line) &&
          !repeated.contains(r.line))
        r.player!.name,
  ];
  final skipped = c.importPlayers(
    valid.map((r) => r.player!).toList(),
    sections: {for (final r in valid) r.player!.id: r.section},
  );
  final bad = rows.where((r) => r.error != null).map((r) => r.line).toList();
  return [
    switch (valid.length - skipped) {
      1 => 'Imported 1 player',
      final n => 'Imported $n players',
    },
    if (byes.isNotEmpty) 'half-point byes read for ${byes.join('; ')}',
    if (inEvent.isNotEmpty) '${inEvent.length} already in the event',
    if (repeated.isNotEmpty) '${repeated.length} repeated in the file',
    if (bad.isNotEmpty)
      '${bad.length} ${bad.length == 1 ? 'row' : 'rows'} without a name left out (line ${bad.join(', ')})',
    if (importWarningSummary(valid) case final warned when warned.isNotEmpty)
      warned,
  ].join(' · ');
}

/// Opens the import window for a file's text (or pasted rows). Nothing is
/// added until Import; returns the import summary, or null if cancelled.
Future<String?> showRosterImport(
  BuildContext context, {
  required TournamentController controller,
  required String source,
  required String filename,
}) => showDialog<String>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.32),
  animationStyle: AnimationStyle.noAnimation,
  builder: (context) => RosterImportDialog(
    controller: controller,
    source: source,
    filename: filename,
  ),
);

/// The player fields a file column can fill, in menu order.
const _fieldLabels = {
  RosterField.name: 'Name',
  RosterField.firstName: 'First name',
  RosterField.lastName: 'Last name',
  RosterField.rating: 'Rating',
  RosterField.memberId: 'US Chess ID',
  RosterField.section: 'Section',
  RosterField.state: 'State',
  RosterField.team: 'Team',
  RosterField.club: 'Club',
  RosterField.expiration: 'Membership expires',
  RosterField.byes: 'Bye rounds',
  RosterField.registrationNote: 'Registration note',
};

/// Standard separators, as a spreadsheet's text import offers them.
const _separators = {',': 'Comma', '\t': 'Tab', ';': 'Semicolon', ' ': 'Space'};

/// A row's status: two lines of it fit the row with room above and below.
const _twoLines = TextStyle(fontSize: 13, height: 1.25);

/// File interpretation stays local until the reviewed rows are imported.
class RosterImportDialog extends StatefulWidget {
  const RosterImportDialog({
    required this.controller,
    required this.source,
    required this.filename,
    super.key,
  });

  final TournamentController controller;
  final String source, filename;

  @override
  State<RosterImportDialog> createState() => _RosterImportDialogState();
}

class _RosterImportDialogState extends State<RosterImportDialog> {
  final separators = <String>{};
  final other = TextEditingController();
  final across = ScrollController(), down = ScrollController();
  String? quote = '"';
  bool merge = false;

  /// What auto-detection picked, kept in view while the TD adjusts it.
  late final String? detected;

  /// Whether the separator settings show. A detected separator is nearly
  /// always right, so they wait behind Change.
  late bool adjusting;
  late RosterTable table;
  late bool hasHeader;
  late Map<RosterField, int> columns;

  /// Choices the TD made, kept when the separator settings change.
  bool headerChosen = false, columnsChosen = false;
  List<ImportRow> rows = [];
  Set<int> existingLines = {}, repeatedLines = {};
  late SectionPlan plan;
  String? importError;
  bool onlyProblems = false;

  @override
  void initState() {
    super.initState();
    detected = detectSeparator(widget.source);
    adjusting = detected == null;
    // None detected means one column (a list of names, or "Last, First"
    // lines). One without its own checkbox (a pipe) goes in Other, where the
    // TD can see and clear it.
    if (detected case final ch?) {
      _separators.containsKey(ch) ? separators.add(ch) : other.text = ch;
    }
    decode();
  }

  @override
  void dispose() {
    other.dispose();
    across.dispose();
    down.dispose();
    super.dispose();
  }

  Set<String> get splitOn => {
    ...separators,
    ...other.text.split('').where((ch) => ch != quote),
  };

  /// Reads the file again with the current separator settings.
  void decode() {
    table = RosterTable.split(
      widget.source,
      separators: splitOn,
      quote: quote,
      merge: merge,
    );
    if (!headerChosen) hasHeader = table.suggestsHeader;
    if (columnsChosen) {
      columns.removeWhere((_, i) => i >= table.columnCount);
      interpret();
    } else {
      suggestColumns();
    }
  }

  void suggestColumns() {
    columns = table.suggestColumns(hasHeader);
    if (columns.containsKey(RosterField.name)) {
      columns
        ..remove(RosterField.firstName)
        ..remove(RosterField.lastName);
    }
    interpret();
  }

  void interpret() {
    importError = null;
    rows = table.interpret(hasHeader: hasHeader, columns: columns);
    final skipped = skippedLines(widget.controller.event!.players, rows);
    existingLines = skipped.inEvent;
    repeatedLines = skipped.repeated;
    plan = importSectionPlan(widget.controller.event!, rows);
    if (!rows.any(_needsLook)) onlyProblems = false;
  }

  void settings(VoidCallback change) => setState(() {
    change();
    decode();
  });

  /// Points column [index] at [field], taking it from any other column.
  /// A full name and first/last names are alternatives.
  void assign(int index, RosterField? field) => setState(() {
    columnsChosen = true;
    columns.removeWhere((f, i) => i == index);
    if (field != null) {
      columns[field] = index;
      if (field == RosterField.name) {
        columns
          ..remove(RosterField.firstName)
          ..remove(RosterField.lastName);
      } else if (field == RosterField.firstName ||
          field == RosterField.lastName) {
        columns.remove(RosterField.name);
      }
    }
    interpret();
  });

  RosterField? fieldOf(int index) =>
      columns.entries.where((e) => e.value == index).firstOrNull?.key;

  String? get mappingError =>
      !columns.containsKey(RosterField.name) &&
          !columns.containsKey(RosterField.firstName) &&
          !columns.containsKey(RosterField.lastName)
      ? 'Choose the column that holds player names'
      : null;

  void commit() {
    try {
      Navigator.of(context).pop(importRosterRows(widget.controller, rows));
    } catch (e) {
      setState(() => importError = plainMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final invalid = rows.where((r) => r.error != null).length;
    final noted = rows.where((r) => r.warnings.isNotEmpty).length;
    final ready =
        rows.length - invalid - existingLines.length - repeatedLines.length;
    final problem = mappingError;
    // A row without a name is nobody, so it is left out and said so; every
    // other row imports, with a note where a field could not be kept.
    final canImport = problem == null && ready > 0;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    return Dialog(
      key: const ValueKey('roster-import'),
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: colors.outline),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          // Room for the usual columns side by side on a wide screen.
          maxWidth: 1400,
          maxHeight: size.height > 820 ? 780 : size.height,
        ),
        child: LayoutBuilder(
          builder: (context, box) => _layout(
            roomy: box.maxHeight >= 560,
            top: [
              // Title
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                child: Row(
                  children: [
                    Text(
                      'Import players',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.filename,
                        style: muted,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close (Esc)',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.outlineVariant),
              _options(context),
              Divider(height: 1, color: colors.outlineVariant),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                // The filter ends where the rows end, in a line that keeps
                // its height when there is nothing to filter.
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: 40),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    runAlignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Choose what each column holds',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            'Columns set to Don’t import are left out',
                            style: muted,
                          ),
                        ],
                      ),
                      if (invalid + noted > 0)
                        SegmentedButton<bool>(
                          key: const ValueKey('import-row-filter'),
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text('All rows (${rows.length})'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('Worth a look (${invalid + noted})'),
                            ),
                          ],
                          selected: {onlyProblems},
                          onSelectionChanged: (v) =>
                              setState(() => onlyProblems = v.first),
                        ),
                    ],
                  ),
                ),
              ),
              if (plan.creates.isNotEmpty) _newSections(context),
            ],
            grid: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: _grid(context),
            ),
            footer: _footer(context, ready, invalid, noted, problem, canImport),
          ),
        ),
      ),
    );
  }

  /// With room, only the rows scroll. In a short window (or with large
  /// text) everything above the footer scrolls together, so the Import
  /// button always stays in view.
  Widget _layout({
    required bool roomy,
    required List<Widget> top,
    required Widget grid,
    required Widget footer,
  }) {
    final rule = Divider(
      height: 1,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (roomy) ...[
          ...top,
          Expanded(child: grid),
        ] else
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...top,
                  SizedBox(height: 320, child: grid),
                ],
              ),
            ),
          ),
        rule,
        footer,
      ],
    );
  }

  Widget _check(
    String key,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PlainCheckbox(
        key: ValueKey(key),
        label: label,
        value: value,
        onChanged: (v) => onChanged(v ?? false),
      ),
      const SizedBox(width: 6),
      ExcludeSemantics(
        child: GestureDetector(
          onTap: () => onChanged(!value),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Text(label),
          ),
        ),
      ),
    ],
  );

  Widget _options(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    String named(String ch) => _separators[ch]?.toLowerCase() ?? ch;
    Widget label(String text) => SizedBox(
      width: 112,
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    return Container(
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // First, so it stays where it is when the settings open under it.
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _check(
                'import-header',
                'First row is column names',
                hasHeader,
                (v) => setState(() {
                  hasHeader = v;
                  headerChosen = true;
                  columnsChosen ? interpret() : suggestColumns();
                }),
              ),
              if (detected case final ch? when !adjusting)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Separated by ${named(ch)} ·'),
                    TextButton(
                      key: const ValueKey('import-change-separator'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: Size.zero,
                      ),
                      onPressed: () => setState(() => adjusting = true),
                      child: const Text('Change'),
                    ),
                  ],
                ),
            ],
          ),
          if (adjusting) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label('Separated by'),
                for (final MapEntry(key: ch, value: name)
                    in _separators.entries)
                  _check(
                    'separator-${name.toLowerCase()}',
                    name,
                    separators.contains(ch),
                    (v) => settings(
                      () => v ? separators.add(ch) : separators.remove(ch),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Other'),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 72,
                      height: controlHeight,
                      child: TextField(
                        key: const ValueKey('import-other-separator'),
                        controller: other,
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                        ),
                        style: const TextStyle(fontFamily: 'SourceCodePro'),
                        onChanged: (_) => settings(() {}),
                      ),
                    ),
                  ],
                ),
                if (detected case final ch?)
                  Text(
                    'Detected ${named(ch)}',
                    key: const ValueKey('import-detected'),
                    style: muted,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label('Text in quotes'),
                SegmentedButton<String>(
                  key: const ValueKey('import-quote'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: '"', label: Text('"  Double')),
                    ButtonSegment(value: "'", label: Text("'  Single")),
                    ButtonSegment(value: '', label: Text('None')),
                  ],
                  selected: {quote ?? ''},
                  onSelectionChanged: (v) =>
                      settings(() => quote = v.first.isEmpty ? null : v.first),
                ),
                _check(
                  'import-merge',
                  'Merge repeated separators',
                  merge,
                  (v) => settings(() => merge = v),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Sections the Section column names that the event does not have yet:
  /// importing starts them, and their format and rounds are set afterwards.
  Widget _newSections(BuildContext context) {
    final muted = TextStyle(
      fontSize: 13,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final n = plan.creates.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Wrap(
        key: const ValueKey('import-new-sections'),
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Starts $n ${n == 1 ? 'section' : 'sections'}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            [
              for (final MapEntry(key: name, value: ids)
                  in plan.creates.entries)
                '$name ${ids.length}',
            ].join(' · '),
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Text('Format and rounds come next, in Set up', style: muted),
        ],
      ),
    );
  }

  /// The section a new player's row lands in, or why it lands in none;
  /// [why] explains a placement that needs the TD's attention.
  ({String text, String? why})? placement(ImportRow r) {
    final p = r.player;
    if (p == null) return null;
    if (plan.skipped[p.id] case final why?) return (text: why, why: why);
    if (plan.joins[p.id] case final id?) {
      final s = widget.controller.event!.sections.firstWhere((s) => s.id == id);
      final problem = eligibilityProblem(widget.controller.event!, p, s);
      return problem == null
          ? (text: s.name, why: null)
          : (text: '${s.name} · outside its rating range', why: problem);
    }
    if (plan.createdFor(p.id) case final name?) {
      return (text: '$name (new)', why: null);
    }
    return null;
  }

  Widget _grid(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _rows(context, constraints.maxWidth),
  );

  Widget _rows(BuildContext context, double available) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final rowWidth = 48.0 * scale, statusWidth = 264.0 * scale;
    // As wide as what the column holds, so names are whole and a state does
    // not take a name's room.
    double fixedWidth(int column) =>
        scale *
        switch (fieldOf(column)) {
          RosterField.name => 224,
          RosterField.firstName ||
          RosterField.lastName ||
          RosterField.section ||
          RosterField.team ||
          RosterField.club => 144,
          RosterField.memberId => 128,
          RosterField.rating || RosterField.state => 96,
          RosterField.byes => 120,
          RosterField.expiration => 200,
          RosterField.registrationNote => 224,
          null => 144,
        };
    final count = table.columnCount;
    var width = rowWidth + statusWidth;
    for (var i = 0; i < count; i++) {
      width += fixedWidth(i);
    }
    // Room left over goes to the names, up to a point.
    final spare = (available - 2 - width).clamp(0.0, 160 * scale);
    double cellWidth(int column) =>
        fixedWidth(column) + (fieldOf(column) == RosterField.name ? spare : 0);
    if (count == 0) {
      return Center(
        child: Text(
          'This file has no rows',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      );
    }
    final byLine = {for (final r in rows) r.line: r};
    final lines = [
      for (final r in rows)
        if (!onlyProblems || _needsLook(r)) r.line,
    ];
    final border = BorderSide(color: colors.outlineVariant);
    final mono = const TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    Widget cell(double width, Widget child, {Color? color}) => Container(
      width: width,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: Alignment.centerLeft,
      child: child,
    );

    Widget status(int line) {
      final r = byLine[line]!;
      if (r.error case final error?) {
        return Row(
          children: [
            Icon(Icons.error_outline, size: 16, color: colors.error),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                error,
                style: _twoLines.copyWith(color: colors.error),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      }
      final skipped = existingLines.contains(line)
          ? 'Already in the event'
          : repeatedLines.contains(line)
          ? 'Repeats an earlier row'
          : null;
      final placed = skipped == null ? placement(r) : null;
      if (skipped == null && r.warnings.isNotEmpty) {
        // The player comes in; what could not be kept is said beside them.
        final note = r.warnings.join(' ');
        return Tooltip(
          message: note,
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: attentionColor(colors)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  ['New player', ?placed?.text, note].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _twoLines.copyWith(color: attentionColor(colors)),
                ),
              ),
            ],
          ),
        );
      }
      final text = Text(
        [skipped ?? 'New player', ?placed?.text].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _twoLines.copyWith(
          color: skipped != null ? colors.onSurfaceVariant : colors.onSurface,
        ),
      );
      if (placed?.why == null) return text;
      return Tooltip(
        message: placed!.why,
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 16, color: attentionColor(colors)),
            const SizedBox(width: 6),
            Expanded(child: text),
          ],
        ),
      );
    }

    final header = Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: border),
      ),
      child: Row(
        children: [
          cell(
            rowWidth,
            Text('Row', style: TextStyle(color: colors.onSurfaceVariant)),
          ),
          // Beside the row number: what is wrong with a row must be read
          // without scrolling to the far side of the file.
          cell(
            statusWidth,
            Text('Status', style: TextStyle(color: colors.onSurfaceVariant)),
          ),
          for (var i = 0; i < count; i++)
            Container(
              width: cellWidth(i),
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PlainSelect<RosterField?>(
                    key: ValueKey('map-column-$i'),
                    dense: true,
                    label: 'Column ${i + 1}',
                    value: fieldOf(i),
                    options: [
                      const SelectOption(null, 'Don’t import'),
                      for (final MapEntry(:key, :value) in _fieldLabels.entries)
                        SelectOption(key, value),
                    ],
                    onChanged: (f) => assign(i, f),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      hasHeader &&
                              table.rows.isNotEmpty &&
                              i < table.rows.first.length &&
                              '${table.rows.first[i]}'.trim().isNotEmpty
                          ? '${table.rows.first[i]}'.trim()
                          : 'Column ${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.fromBorderSide(border),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LayoutBuilder(
          builder: (context, constraints) => Scrollbar(
            controller: across,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: across,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width < constraints.maxWidth
                    ? constraints.maxWidth
                    : width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    header,
                    Expanded(
                      child: lines.isEmpty
                          ? Center(
                              child: Text(
                                'No player rows',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            )
                          : Scrollbar(
                              controller: down,
                              thumbVisibility: true,
                              child: ListView.builder(
                                controller: down,
                                key: const ValueKey('import-rows'),
                                itemCount: lines.length,
                                itemExtent: 40 * scale,
                                // Room for the scrollbar under the last row.
                                padding: const EdgeInsets.only(bottom: 12),
                                itemBuilder: (context, index) {
                                  final line = lines[index];
                                  final cells = line - 1 < table.rows.length
                                      ? table.rows[line - 1]
                                      : const <dynamic>[];
                                  final error = byLine[line]!.error != null;
                                  return Container(
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: colors.outlineVariant
                                              .withValues(alpha: 0.5),
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        cell(
                                          rowWidth,
                                          Text(
                                            '$line',
                                            style: mono.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        cell(statusWidth, status(line)),
                                        for (var i = 0; i < count; i++)
                                          cell(
                                            cellWidth(i),
                                            Text(
                                              i < cells.length
                                                  ? '${cells[i]}'
                                                  : '',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color:
                                                    fieldOf(i) == null && !error
                                                    ? colors.onSurfaceVariant
                                                    : colors.onSurface,
                                              ),
                                            ),
                                            color: fieldOf(i) == null
                                                ? colors.surface
                                                : null,
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(
    BuildContext context,
    int ready,
    int invalid,
    int noted,
    String? problem,
    bool canImport,
  ) {
    final colors = Theme.of(context).colorScheme;
    final existing = existingLines.length, repeated = repeatedLines.length;
    final message = problem ?? importError;
    final summary = [
      '$ready new ${ready == 1 ? 'player' : 'players'}',
      if (existing > 0) '$existing already in the event',
      if (repeated > 0) '$repeated repeated in the file',
      if (noted > 0) '$noted imported with a note',
      if (invalid > 0)
        '$invalid ${invalid == 1 ? 'row has' : 'rows have'} no name and '
            '${invalid == 1 ? 'is' : 'are'} left out',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  message ?? summary,
                  key: const ValueKey('import-summary'),
                  style: TextStyle(
                    color: message != null ? colors.error : colors.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm-roster-import'),
                onPressed: canImport ? commit : null,
                child: Text(
                  'Import $ready ${ready == 1 ? 'player' : 'players'}',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
