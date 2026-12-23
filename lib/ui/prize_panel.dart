import 'dart:async';

import 'package:flutter/material.dart';

import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/prizes.dart';
import '../infrastructure/reports.dart' show ReportKind;
import 'pane_controls.dart';
import 'panels.dart' show showPrint;
import 'controller_listener.dart';
import 'select.dart';
import 'side_panel.dart';
import 'theme.dart';

/// Rules 32–33: the announced prize table of one section, edited in place:
/// fund, terms and one row per prize, with the summary and the prize report
/// at the end. Every change applies at once as its own undoable step, and
/// the footer says so. Opened from Awards and from the section's settings.
class PrizeTablePanel extends StatefulWidget {
  const PrizeTablePanel({
    required this.controller,
    required this.sectionId,
    required this.onClose,
    this.backLabel,
    super.key,
  });
  final TournamentController controller;
  final String sectionId;
  final VoidCallback onClose;

  /// Set when the panel was opened from another one, which Done returns to.
  final String? backLabel;
  @override
  State<PrizeTablePanel> createState() => _PrizeTablePanelState();
}

class _PrizeTablePanelState extends State<PrizeTablePanel>
    with ListensToController<PrizeTablePanel> {
  String? error;

  /// The prize just added, whose cash field takes the cursor as it appears.
  String? added;

  @override
  Listenable controllerOf(PrizeTablePanel widget) => widget.controller;

  /// Done, the close button and Esc. The field being typed in saves first;
  /// if it cannot, the panel stays once to say why.
  void close() {
    final before = error, typing = FocusManager.instance.primaryFocus;
    typing?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    if (error != null && error != before) {
      typing?.requestFocus();
      return;
    }
    widget.onClose();
  }

  Section? get section => widget.controller.event?.sections
      .where((s) => s.id == widget.sectionId)
      .firstOrNull;

  void apply(PrizeTable Function(PrizeTable) edit) {
    final c = widget.controller, s = section;
    if (s == null) return;
    try {
      final next = edit(s.prizes);
      c.change(
        'Edit prizes for ${s.name}',
        c.event!.copy(
          sections: [
            for (final x in c.event!.sections)
              x.id == s.id ? x.copy(prizes: next) : x,
          ],
        ),
      );
      if (error != null && mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = plainMessage(e));
    }
  }

  void editPrize(String id, Prize Function(Prize) edit) => apply(
    (t) => t.copy(
      list: [
        for (final p in t.list)
          p.id == id ? renumberedPrize(p, edit(p), t.list) : p,
      ],
    ),
  );

  /// Sections other than this one that have no prizes yet.
  List<Section> get unprized => [
    for (final x in widget.controller.event!.sections)
      if (x.id != widget.sectionId && !x.sideGames && x.prizes.list.isEmpty) x,
  ];

  /// Gives every section without prizes this section's prize list and
  /// terms, as one undoable change. Sections with prizes keep theirs.
  void copyToUnprized() {
    final c = widget.controller, s = section;
    if (s == null) return;
    final table = s.prizes;
    final targets = {for (final x in unprized) x.id};
    if (targets.isEmpty || table.isEmpty) return;
    try {
      c.change(
        'Copy ${s.name} prizes to ${targets.length} '
        '${targets.length == 1 ? 'section' : 'sections'}',
        c.event!.copy(
          sections: [
            for (final x in c.event!.sections)
              if (targets.contains(x.id))
                x.copy(
                  prizes: PrizeTable.fromJson({
                    ...x.prizes.toJson(),
                    ...table
                        .copy(
                          list: [
                            for (final p in table.individual.list)
                              Prize.fromJson({
                                ...p.toJson(),
                                'id': c.newId(),
                              }).copy(eligible: const []),
                          ],
                        )
                        .toJson()
                      ..remove('teams'),
                  }),
                )
              else
                x,
          ],
        ),
      );
      if (error != null && mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = plainMessage(e));
    }
  }

  void addPrize() {
    final s = section;
    if (s == null) return;
    final prize = Prize(id: widget.controller.newId());
    added = prize.id;
    apply(
      (t) => t.copy(
        list: [
          ...t.list,
          prize.copy(place: nextPrizePlace(prize, t.list)),
        ],
      ),
    );
    // Only this once: Redo bringing the row back leaves the cursor alone.
    WidgetsBinding.instance.addPostFrameCallback((_) => added = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = section, colors = Theme.of(context).colorScheme;
    if (s == null) {
      return SidePanel(
        key: ValueKey('prizes-${widget.sectionId}'),
        title: 'Section removed',
        onClose: widget.onClose,
        backLabel: widget.backLabel,
        children: const [Text('This section no longer exists.')],
      );
    }
    final table = s.prizes;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    // How many entrants could win each prize; nothing to count before
    // anyone has entered.
    final canWin = s.players.isEmpty || table.isEmpty
        ? const <String, int>{}
        : allocatePrizes(widget.controller.event!, s).eligible;
    return SidePanel(
      key: ValueKey('prizes-${s.id}'),
      // The kind of panel first: a long section name is cut at its end.
      title: 'Prizes · ${s.name}',
      onClose: close,
      backLabel: widget.backLabel,
      // Nothing here waits for a Save, so there is none to press.
      footer: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error!,
                key: const ValueKey('prize-error'),
                style: TextStyle(color: colors.error),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(child: Text('Each change saves at once.', style: muted)),
            const SizedBox(width: 12),
            OutlinedButton(
              key: const ValueKey('prizes-done'),
              onPressed: close,
              child: const Text('Done'),
            ),
          ],
        ),
      ],
      children: [
        Text(
          'The prizes as announced. Tied cash prizes pool and split; '
          'a trophy, medal or other award goes by tie-breaks.',
          style: muted,
        ),
        const SizedBox(height: 16),
        // A line each: side by side the panel cut the label short.
        _CommitField(
          key: const ValueKey('prize-based-on'),
          takesCursor: true,
          label: 'Based on this many entries',
          hint: '0 = guaranteed',
          value: table.basedOn == 0 ? '' : '${table.basedOn}',
          onCommit: (v) => apply((t) => t.copy(basedOn: _whole(v, 'Based on'))),
        ),
        const SizedBox(height: 12),
        _CommitField(
          key: const ValueKey('prize-fund'),
          label: 'Announced fund \$',
          value: _money(table.fundCents),
          onCommit: (v) =>
              apply((t) => t.copy(fundCents: _cents(v, 'Announced fund'))),
        ),
        const SizedBox(height: 12),
        _CommitField(
          key: const ValueKey('prize-unrated-cap'),
          label: 'Unrated prize limit \$',
          hint: 'blank = no limit',
          value: _money(table.unratedCapCents),
          onCommit: (v) =>
              apply((t) => t.copy(unratedCapCents: _cents(v, 'Unrated limit'))),
        ),
        PlainCheckRow(
          key: const ValueKey('prize-withdrawn'),
          title: const Text('Withdrawn players stay eligible'),
          value: table.withdrawnEligible,
          onChanged: (v) => apply((t) => t.copy(withdrawnEligible: v)),
        ),
        const SizedBox(height: 12),
        if (table.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('No prizes yet.', style: muted),
          ),
        for (final p in table.list) _prizeRow(context, s, table, p, canWin),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('add-prize'),
              onPressed: addPrize,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add prize'),
            ),
            if (!table.isEmpty && unprized.isNotEmpty)
              OutlinedButton(
                key: const ValueKey('copy-prizes'),
                onPressed: copyToUnprized,
                child: Text(
                  'Copy to ${unprized.length} '
                  '${unprized.length == 1 ? 'section' : 'sections'} '
                  'without prizes',
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        // The button at the edge, where a growing total does not push it.
        Row(
          children: [
            Expanded(
              child: Text(
                '${table.list.length} ${table.list.length == 1 ? 'prize' : 'prizes'}'
                ' · ${dollars(table.list.fold(0, (sum, p) => sum + p.cents))} in cash',
                key: const ValueKey('prize-summary'),
                style: muted,
              ),
            ),
            TextButton(
              key: const ValueKey('prize-report'),
              onPressed: () => showPrint(
                context,
                widget.controller.event!,
                sectionId: s.id,
                kind: ReportKind.prizes,
              ),
              child: const Text('Prize report…'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _prizeRow(
    BuildContext context,
    Section s,
    PrizeTable table,
    Prize p,
    Map<String, int> canWin,
  ) {
    final colors = Theme.of(context).colorScheme;
    final named = p.kind == PrizeKind.junior || p.kind == PrizeKind.senior;
    return Container(
      key: ValueKey('prize-${p.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _CommitField(
                  key: ValueKey('prize-label-${p.id}'),
                  label: 'Label',
                  hint: p.describe(),
                  value: p.label,
                  onCommit: (v) =>
                      editPrize(p.id, (x) => x.copy(label: v.trim())),
                ),
              ),
              IconButton(
                key: ValueKey('remove-prize-${p.id}'),
                tooltip: 'Remove prize',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => apply(
                  (t) => t.copy(
                    list: [
                      for (final x in t.list)
                        if (x.id != p.id) x,
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: PlainSelect<PrizeKind>(
                  key: ValueKey('prize-kind-${p.id}'),
                  label: 'Kind',
                  value: p.kind,
                  options: [
                    for (final k in PrizeKind.values) SelectOption(k, k.label),
                  ],
                  onChanged: (k) => editPrize(p.id, (x) => x.copy(kind: k)),
                ),
              ),
              if (p.kind != PrizeKind.points) ...[
                const SizedBox(width: 8),
                SizedBox(
                  // Its label is whole at large text too.
                  width: MediaQuery.textScalerOf(
                    context,
                  ).scale(72).clamp(72, 110),
                  child: _CommitField(
                    key: ValueKey('prize-place-${p.id}'),
                    label: 'Place',
                    value: '${p.place}',
                    onCommit: (v) => editPrize(
                      p.id,
                      (x) => x.copy(place: _whole(v, 'Place', min: 1)),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (p.kind == PrizeKind.classRange ||
              p.kind == PrizeKind.under ||
              p.kind == PrizeKind.points) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (p.kind == PrizeKind.classRange) ...[
                  Expanded(
                    child: _CommitField(
                      key: ValueKey('prize-min-${p.id}'),
                      label: 'From rating',
                      value: p.min == 0 ? '' : '${p.min}',
                      onCommit: (v) => editPrize(
                        p.id,
                        (x) => x.copy(min: _whole(v, 'From rating')),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _CommitField(
                      key: ValueKey('prize-max-${p.id}'),
                      label: 'To rating',
                      value: p.max == 0 ? '' : '${p.max}',
                      onCommit: (v) => editPrize(
                        p.id,
                        (x) => x.copy(max: _whole(v, 'To rating')),
                      ),
                    ),
                  ),
                ],
                if (p.kind == PrizeKind.under)
                  Expanded(
                    child: _CommitField(
                      key: ValueKey('prize-max-${p.id}'),
                      label: 'Under rating',
                      value: p.max == 0 ? '' : '${p.max}',
                      onCommit: (v) => editPrize(
                        p.id,
                        (x) => x.copy(max: _whole(v, 'Under rating')),
                      ),
                    ),
                  ),
                if (p.kind == PrizeKind.points)
                  Expanded(
                    child: _CommitField(
                      key: ValueKey('prize-points-${p.id}'),
                      label: 'Points scored',
                      value: p.points == 0 ? '' : scoreText(p.points),
                      onCommit: (v) =>
                          editPrize(p.id, (x) => x.copy(points: _halves(v))),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 110,
                child: _CommitField(
                  key: ValueKey('prize-cents-${p.id}'),
                  label: 'Cash \$',
                  takesCursor: p.id == added,
                  value: _money(p.cents),
                  onCommit: (v) =>
                      editPrize(p.id, (x) => x.copy(cents: _cents(v, 'Cash'))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CommitField(
                  key: ValueKey('prize-award-${p.id}'),
                  label: 'Award',
                  hint: 'cash only',
                  value: p.award,
                  onCommit: (v) => editPrize(
                    p.id,
                    (x) => v.trim().isEmpty
                        ? x.copy(trophy: false)
                        : x.copy(item: v.trim()),
                  ),
                ),
              ),
            ],
          ),
          if (canWin[p.id] case final n?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                n == 0
                    ? 'Nobody entered can win this. Check its rating range '
                          'and the players it names.'
                    : '$n ${n == 1 ? 'entrant' : 'entrants'} can win this',
                key: ValueKey('prize-can-win-${p.id}'),
                style: TextStyle(
                  fontSize: 12,
                  color: n == 0 ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ),
          if (table.basedOn > 0)
            PlainCheckRow(
              key: ValueKey('prize-guaranteed-${p.id}'),
              title: const Text('Guaranteed in full'),
              value: p.guaranteed,
              onChanged: (v) => editPrize(p.id, (x) => x.copy(guaranteed: v)),
            ),
          if (named) ...[
            const SizedBox(height: 4),
            Text(
              'Who qualifies (no birth dates are kept):',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final id in s.players)
                  FilterChip(
                    chipAnimationStyle: noChipAnimation,
                    key: ValueKey('prize-eligible-${p.id}-$id'),
                    label: Text(
                      widget.controller.event!.player(id).name,
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                    selected: p.eligible.contains(id),
                    onSelected: (on) => editPrize(
                      p.id,
                      (x) => x.copy(
                        eligible: on
                            ? [...x.eligible, id]
                            : x.eligible.where((e) => e != id).toList(),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _money(int cents) => cents == 0
    ? ''
    : cents % 100 == 0
    ? '${cents ~/ 100}'
    : (cents / 100).toStringAsFixed(2);

int _cents(String text, String label) {
  final t = text.trim().replaceAll(RegExp(r'[\$,\s]'), '');
  if (t.isEmpty) return 0;
  final value = double.tryParse(t);
  if (value == null || value < 0) {
    throw TournamentException('$label must be a dollar amount.');
  }
  return (value * 100).round();
}

int _whole(String text, String label, {int min = 0}) {
  final t = text.trim();
  if (t.isEmpty) return min;
  final value = int.tryParse(t);
  if (value == null || value < min) {
    throw TournamentException('$label must be a whole number of $min or more.');
  }
  return value;
}

int _halves(String text) {
  final t = text.trim().replaceAll('½', '.5');
  if (t.isEmpty) return 0;
  final value = double.tryParse(t);
  if (value == null || value < 0 || (value * 2) % 1 != 0) {
    throw const TournamentException('Points are whole or half points.');
  }
  return (value * 2).round();
}

/// A text field that applies on Enter or when focus leaves, and follows
/// the saved value when it changes underneath it (undo, automation).
class _CommitField extends StatefulWidget {
  const _CommitField({
    required this.label,
    required this.value,
    required this.onCommit,
    this.hint,
    this.takesCursor = false,
    super.key,
  });

  /// Whether the cursor goes here as the field appears.
  final bool takesCursor;
  final String label, value;
  final String? hint;
  final ValueChanged<String> onCommit;
  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final controller = TextEditingController(text: widget.value);
  final focus = FocusNode();
  String committed = '';

  @override
  void initState() {
    super.initState();
    committed = widget.value;
    focus.addListener(() {
      if (!focus.hasFocus) commit();
    });
    if (!widget.takesCursor) return;
    // Asked for once laid out: the page takes the focus on any click.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      focus.requestFocus();
      // With the rest of its row and the button that adds the next one.
      final box = context.findRenderObject()! as RenderBox;
      box.showOnScreen(
        rect: Rect.fromLTWH(0, 0, box.size.width, box.size.height + 140),
      );
    });
  }

  @override
  void didUpdateWidget(_CommitField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !focus.hasFocus) {
      controller.text = widget.value;
      committed = widget.value;
    }
  }

  @override
  void dispose() {
    // Closing the panel mid-edit keeps what was typed. The save runs after
    // the tree is unlocked, since it notifies the whole workspace.
    final pending = controller.text, onCommit = widget.onCommit;
    if (pending != committed) {
      committed = pending;
      scheduleMicrotask(() => onCommit(pending));
    }
    focus.dispose();
    controller.dispose();
    super.dispose();
  }

  void commit() {
    if (controller.text == committed) return;
    committed = controller.text;
    widget.onCommit(controller.text);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focus,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      isDense: true,
    ),
    onEditingComplete: keepCursor,
    onSubmitted: (_) => commit(),
  );
}
