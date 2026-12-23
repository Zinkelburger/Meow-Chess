import 'dart:async';

import 'package:flutter/material.dart';

import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/prizes.dart';
import '../infrastructure/reports.dart' show ReportKind;
import 'pane_controls.dart';
import 'panels.dart' show SavesOnLeave, showPrint;
import 'controller_listener.dart';
import 'drafts.dart';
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
    with ListensToController<PrizeTablePanel>, SavesOnLeave<PrizeTablePanel> {
  String? error;

  /// The prize just added, whose cash field takes the cursor as it appears.
  String? added;

  /// The cursor goes to the first field as the panel opens, and not when a
  /// change to the prizes brings that field back.
  bool opening = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => opening = false);
  }

  @override
  Listenable controllerOf(PrizeTablePanel widget) => widget.controller;

  /// The field with the cursor, and one whose value could not be saved.
  _CommitFieldState? typing, wrong;

  /// Whether leaving was already refused for [wrong]: it is once, to say why,
  /// and the next try goes.
  bool told = false;

  @override
  bool get unsaved => (typing?.edited ?? false) || (wrong != null && !told);

  @override
  bool saveEdit() {
    typing?.commit();
    final field = wrong;
    if (field == null || told) return true;
    told = true;
    // Another field saved since would have cleared the message.
    field.widget.onCommit(field.controller.text);
    field.takeCursor();
    return false;
  }

  /// Done, the close button and Esc. The field being typed in saves first;
  /// if it cannot, the panel stays once to say why.
  void close() {
    if (saveBeforeLeaving()) widget.onClose();
  }

  Section? get section => widget.controller.event?.sections
      .where((s) => s.id == widget.sectionId)
      .firstOrNull;

  /// Whether [edit] could be saved; if not, the panel says why.
  bool apply(PrizeTable Function(PrizeTable) edit) {
    final c = widget.controller, s = section;
    if (s == null) return true;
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
      return true;
    } catch (e) {
      if (mounted) setState(() => error = plainMessage(e));
      return false;
    }
  }

  bool editPrize(String id, Prize Function(Prize) edit) => apply(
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
    final allocation = s.players.isEmpty || table.isEmpty
        ? null
        : allocatePrizes(widget.controller.event!, s);
    final terms = [
      Text(
        'The prizes as announced. Tied cash prizes pool and split; '
        'a trophy, medal or other award goes by tie-breaks.',
        style: muted,
      ),
      const SizedBox(height: 16),
      // A line each: side by side the panel cut the label short.
      _CommitField(
        key: const ValueKey('prize-based-on'),
        takesCursor: opening && !table.isEmpty,
        label: 'Based on this many entries',
        hint: '0 = guaranteed',
        value: table.basedOn == 0 ? '' : '${table.basedOn}',
        onCommit: (v) => apply((t) => t.copy(basedOn: _whole(v, 'Based on'))),
      ),
      const SizedBox(height: 12),
      if (!table.isEmpty) ...[
        _CommitField(
          key: const ValueKey('prize-fund'),
          label: 'Announced fund \$',
          value: _money(table.fundCents),
          onCommit: (v) =>
              apply((t) => t.copy(fundCents: _cents(v, 'Announced fund'))),
        ),
        const SizedBox(height: 12),
      ],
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
    ];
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
            Expanded(
              child: Text(
                table.isEmpty
                    ? 'What you type stays if you close this.'
                    : 'Each change saves at once.',
                style: muted,
              ),
            ),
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
        // The form for the first prizes comes before the terms, so all of it
        // and Add prize are in view. It asks for the fund itself.
        if (table.isEmpty)
          _QuickStart(
            key: ValueKey('quick-prizes-${s.id}'),
            draftKey: 'draft-first-prizes-${s.id}',
            controller: widget.controller,
            fundCents: table.fundCents,
            takesCursor: opening,
            onCreate: (fund, prizes) {
              apply((t) => t.copy(fundCents: fund, list: prizes));
              if (error == null) {
                widget.controller.workspaceState.write(
                  'draft-first-prizes-${s.id}',
                  '',
                );
              }
            },
          )
        else
          ...terms,
        for (final p in table.list) _prizeRow(context, s, table, p, allocation),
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
        if (table.isEmpty) ...[const Divider(height: 32), ...terms],
        const SizedBox(height: 12),
        // The button at the edge, where a growing total does not push it.
        if (!table.isEmpty)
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
                  widget.controller.pairingEvent,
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
    PrizeAllocation? allocation,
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
          if (allocation?.eligible[p.id] case final n?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                n == 0 && allocation!.everyoneLeft
                    ? 'Every player left early, so nobody can win this.'
                    : n == 0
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

/// The first prizes of a section worked out from its fund: the cash, how the
/// places share it, and a prize for each class, with the result written out
/// before anything is saved. Shown while the section has no prizes; one step
/// that Undo takes back.
class _QuickStart extends StatefulWidget {
  const _QuickStart({
    required this.controller,
    required this.draftKey,
    required this.fundCents,
    required this.takesCursor,
    required this.onCreate,
    super.key,
  });
  final TournamentController controller;

  /// Where what is typed is kept until the prizes are made.
  final String draftKey;

  /// The announced fund, offered as the cash to split.
  final int fundCents;

  /// Whether the cursor goes to the cash as the form appears.
  final bool takesCursor;
  final void Function(int fundCents, List<Prize> prizes) onCreate;

  @override
  State<_QuickStart> createState() => _QuickStartState();
}

class _QuickStartState extends State<_QuickStart> {
  final fund = TextEditingController(), split = TextEditingController();
  final under = TextEditingController(), underCash = TextEditingController();

  /// Cents the places are rounded to, as text like the rest of the draft.
  final round = TextEditingController();
  final fundFocus = FocusNode(debugLabel: 'cash to split');
  late final FormDraft draft;
  int get roundCents => int.tryParse(round.text) ?? 500;

  static const _splits = ['100', '60/40', '50/30/20', '40/30/20/10'];

  @override
  void initState() {
    super.initState();
    draft = FormDraft(
      widget.controller.workspaceState,
      widget.draftKey,
      {
        'fund': fund,
        'split': split,
        'under': under,
        'underCash': underCash,
        'round': round,
      },
      {
        'fund': _money(widget.fundCents),
        'split': '50/30/20',
        'under': '',
        'underCash': '',
        'round': '500',
      },
    );
    if (!widget.takesCursor) return;
    // Asked for once laid out: the page takes the focus on any click.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) fundFocus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(_QuickStart old) {
    super.didUpdateWidget(old);
    if (old.fundCents != widget.fundCents) {
      draft.reconcile({'fund': _money(widget.fundCents)});
    }
  }

  @override
  void dispose() {
    draft.dispose();
    for (final field in [fund, split, under, underCash, round]) {
      field.dispose();
    }
    fundFocus.dispose();
    super.dispose();
  }

  static List<int> _numbers(String text, String label) => [
    for (final part in text.split(RegExp(r'[^0-9.]+')))
      if (part.isNotEmpty) _whole(part, label),
  ];

  (int, List<Prize>) work(String Function() newId) {
    final cents = _cents(fund.text, 'Cash to split');
    return (
      cents,
      splitFund(
        fundCents: cents,
        split: _numbers(split.text, 'Each share'),
        under: _numbers(under.text, 'Each class rating'),
        underCents: _cents(underCash.text, 'Each class prize'),
        roundCents: roundCents,
        newId: newId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    String said;
    var ready = false;
    if (fund.text.trim().isEmpty) {
      said = 'Enter the cash to see the prizes.';
    } else {
      try {
        final (_, prizes) = work(() => '-');
        said = [
          for (final p in prizes) '${p.title} ${dollars(p.cents)}',
        ].join(' · ');
        ready = true;
      } catch (e) {
        said = plainMessage(e);
      }
    }
    Widget input(
      String key,
      TextEditingController controller,
      String label, {
      String? hint,
      FocusNode? focus,
    }) => TextField(
      key: ValueKey(key),
      controller: controller,
      focusNode: focus,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
      ),
      onChanged: (_) => setState(() {}),
      onEditingComplete: keepCursor,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Work them out from the fund',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: input(
                'quick-fund',
                fund,
                'Cash to split \$',
                focus: fundFocus,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PlainSelect<int>(
                key: const ValueKey('quick-round'),
                label: 'Round places to',
                value: roundCents,
                options: const [
                  SelectOption(100, r'$1'),
                  SelectOption(500, r'$5'),
                  SelectOption(1000, r'$10'),
                ],
                onChanged: (v) => setState(() => round.text = '$v'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        input('quick-split', split, 'Share of each place, %', hint: '50/30/20'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in _splits)
              ChoiceChip(
                key: ValueKey('quick-split-$preset'),
                chipAnimationStyle: noChipAnimation,
                showCheckmark: false,
                label: Text(preset == '100' ? '1st only' : preset),
                selected: split.text.trim() == preset,
                onSelected: (_) => setState(() => split.text = preset),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: input(
                'quick-under',
                under,
                'Class prizes under',
                hint: '1800, 1600, 1400',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: input('quick-under-cash', underCash, 'Each \$'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Three lines whatever it says, so the button stays put as the
        // director types.
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: MediaQuery.textScalerOf(context).scale(60),
          ),
          child: Semantics(
            liveRegion: true,
            child: Text(
              said,
              key: const ValueKey('quick-preview'),
              style: ready
                  ? TextStyle(fontSize: 13, color: colors.onSurface)
                  : muted,
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            key: const ValueKey('quick-create'),
            onPressed: !ready
                ? null
                : () {
                    final (cents, prizes) = work(widget.controller.newId);
                    widget.onCreate(cents, prizes);
                  },
            child: const Text('Create these prizes'),
          ),
        ),
        const Divider(height: 24),
      ],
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

  /// Saves the text; false when it could not, and the panel says why.
  final bool Function(String text) onCommit;
  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final controller = TextEditingController(text: widget.value);
  final focus = FocusNode();
  String committed = '';

  /// The panel, which asks the field to save before it is left.
  late final _PrizeTablePanelState panel;
  bool get edited => controller.text != committed;

  @override
  void initState() {
    super.initState();
    panel = context.findAncestorStateOfType<_PrizeTablePanelState>()!;
    committed = widget.value;
    focus.addListener(() {
      if (focus.hasFocus) {
        panel.typing = this;
      } else {
        commit();
        if (panel.typing == this) panel.typing = null;
      }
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
      if (panel.wrong == this) panel.wrong = null;
    }
  }

  /// Once laid out: a click that left the field takes the focus after it.
  void takeCursor() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) focus.requestFocus();
  });

  @override
  void dispose() {
    // Closing the panel mid-edit keeps what was typed. The save runs after
    // the tree is unlocked, since it notifies the whole workspace.
    if (panel.typing == this) panel.typing = null;
    if (panel.wrong == this) panel.wrong = null;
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
    if (!edited) return;
    committed = controller.text;
    if (!widget.onCommit(committed)) {
      panel
        ..wrong = this
        ..told = false;
    } else if (panel.wrong == this) {
      panel.wrong = null;
    }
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
