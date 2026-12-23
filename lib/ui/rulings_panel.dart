import 'package:flutter/material.dart';

import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/rulings.dart';
import 'pane_controls.dart';
import 'controller_listener.dart';
import 'drafts.dart';
import 'history_panel.dart' show historyTime;
import 'select.dart';
import 'side_panel.dart';

/// Rules 13I, 20K, 18G and 21H–21L: the event's log of rulings, penalties,
/// appeals and adjudications, newest first, with an inline form to add one.
/// Entries apply at once and undo like any change.
class RulingsPanel extends StatefulWidget {
  const RulingsPanel({
    required this.controller,
    required this.onClose,
    super.key,
  });
  final TournamentController controller;
  final VoidCallback onClose;

  @override
  State<RulingsPanel> createState() => _RulingsPanelState();
}

class _RulingsPanelState extends State<RulingsPanel>
    with ListensToController<RulingsPanel> {
  TournamentController get c => widget.controller;
  @override
  Listenable controllerOf(RulingsPanel widget) => widget.controller;
  final text = TextEditingController();
  final outcome = TextEditingController();
  final decidedBy = TextEditingController();
  final round = TextEditingController();
  final playerSearch = TextEditingController();
  final playerFocus = FocusNode(debugLabel: 'ruling player');

  // Choices are kept as text too, so the draft holds the whole entry.
  final kindText = TextEditingController();
  final sectionText = TextEditingController();
  final playersText = TextEditingController();
  late final fields = {
    'kind': kindText,
    'section': sectionText,
    'round': round,
    'players': playersText,
    'playerSearch': playerSearch,
    'text': text,
    'outcome': outcome,
    'decidedBy': decidedBy,
  };

  /// A half-typed entry waits here while the panel is closed: closing never
  /// logs a ruling.
  late final FormDraft draft;
  String? error;

  Map<String, String> get blank => {
    for (final key in fields.keys) key: '',
    'kind': 'ruling',
    'decidedBy': c.event!.tdId,
  };

  String get kind =>
      rulingKinds.containsKey(kindText.text) ? kindText.text : 'ruling';
  String? get sectionId =>
      c.event!.sections.where((s) => s.id == sectionText.text).firstOrNull?.id;

  /// The players involved who are still in the event.
  List<String> get players {
    final ids = playersText.text.split('\n');
    return [
      for (final p in c.event!.players)
        if (ids.contains(p.id)) p.id,
    ]..sort((a, b) => ids.indexOf(a) - ids.indexOf(b));
  }

  set players(List<String> ids) => playersText.text = ids.join('\n');

  @override
  void initState() {
    super.initState();
    draft = FormDraft(c.workspaceState, 'draft-ruling', fields, blank);
  }

  @override
  void dispose() {
    draft.dispose();
    for (final t in fields.values) {
      t.dispose();
    }
    playerFocus.dispose();
    super.dispose();
  }

  /// Players whose name holds what was typed in Players involved.
  Iterable<Player> matching(String typed) {
    final q = typed.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return c.event!.players.where(
      (o) => !players.contains(o.id) && o.name.toLowerCase().contains(q),
    );
  }

  void addPlayer(Player p) => setState(() {
    players = [...players, p.id];
    playerSearch.clear();
    error = null;
  });

  /// A name typed but not picked from the list still belongs in the entry:
  /// it is added when it can mean only one player and refused otherwise,
  /// never left out.
  void takeTypedPlayer() {
    final typed = playerSearch.text.trim();
    if (typed.isEmpty) return;
    final found = matching(typed).toList();
    final exact = [
      for (final p in found)
        if (p.name.toLowerCase() == typed.toLowerCase()) p,
    ];
    final player = exact.length == 1
        ? exact.single
        : exact.isEmpty && found.length == 1
        ? found.single
        : null;
    if (player != null) return addPlayer(player);
    if (players.any(
      (id) => c.event!.player(id).name.toLowerCase() == typed.toLowerCase(),
    )) {
      return playerSearch.clear();
    }
    playerFocus.requestFocus();
    throw TournamentException(
      found.isEmpty
          ? 'No player here is named “$typed”. Pick the player from the list, or put the name in the ruling itself.'
          : '“$typed” fits ${found.length} players. Pick one from the list.',
    );
  }

  void log() {
    try {
      takeTypedPlayer();
      final r = round.text.trim();
      final number = r.isEmpty ? 0 : int.tryParse(r);
      if (number == null || number < 0) {
        throw const TournamentException('Enter the round as a number.');
      }
      c.logRuling(
        kind: kind,
        text: text.text,
        round: number,
        section: sectionId ?? '',
        players: players,
        decidedBy: decidedBy.text,
        outcome: outcome.text,
      );
      // The next entry is often about the same round.
      draft.reset({...draft.values, 'text': '', 'outcome': '', 'players': ''});
      setState(() => error = null);
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    final e = c.event!;
    final entries = [...e.rulings]
      ..sort((a, b) => '${b['at']}'.compareTo('${a['at']}'));
    String name(Object? id) =>
        e.players.where((p) => p.id == id).map((p) => p.name).firstOrNull ??
        '$id';
    String sectionName(Object? id) =>
        e.sections.where((s) => s.id == id).map((s) => s.name).firstOrNull ??
        '';
    return SidePanel(
      key: const ValueKey('rulings-panel'),
      title: 'Rulings',
      onClose: widget.onClose,
      footer: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: colors.error)),
          ),
        // Above the buttons, so they stay where they are.
        ListenableBuilder(
          listenable: Listenable.merge(fields.values.toList()),
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DraftStatus(
                draft: draft,
                pending: 'Not logged yet · kept as a draft',
              ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('log-ruling'),
                    onPressed: log,
                    child: const Text('Log ruling'),
                  ),
                  TextButton(
                    onPressed: draft.dirty
                        ? () => setState(() {
                            draft.reset(blank);
                            error = null;
                          })
                        : null,
                    child: const Text('Discard draft'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
      children: [
        PlainSelect<String>(
          key: const ValueKey('ruling-kind'),
          value: kind,
          label: 'Kind',
          options: [
            for (final k in rulingKinds.entries) SelectOption(k.key, k.value),
          ],
          onChanged: (v) => setState(() => kindText.text = v),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 88,
              child: TextField(
                key: const ValueKey('ruling-round'),
                controller: round,
                decoration: const InputDecoration(labelText: 'Round'),
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PlainSelect<String?>(
                key: const ValueKey('ruling-section'),
                value: sectionId,
                label: 'Section',
                options: [
                  const SelectOption(null, 'Any section'),
                  for (final s in e.sections) SelectOption(s.id, s.name),
                ],
                onChanged: (v) => setState(() => sectionText.text = v ?? ''),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (players.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final id in players)
                InputChip(
                  label: Text(name(id)),
                  onDeleted: () =>
                      setState(() => players = [...players]..remove(id)),
                ),
            ],
          ),
        // Typed, not scrolled: a club event has 100+ names.
        Autocomplete<Player>(
          textEditingController: playerSearch,
          focusNode: playerFocus,
          displayStringForOption: (o) => o.name,
          optionsBuilder: (value) => matching(value.text),
          onSelected: addPlayer,
          fieldViewBuilder: (context, field, focus, submit) => TextField(
            key: const ValueKey('ruling-player'),
            controller: field,
            focusNode: focus,
            decoration: const InputDecoration(labelText: 'Players involved'),
            onEditingComplete: keepCursor,
            onSubmitted: (_) => submit(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('ruling-text'),
          controller: text,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'What was ruled, and why',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('ruling-outcome'),
          controller: outcome,
          decoration: const InputDecoration(
            labelText: 'Outcome',
            hintText: 'Penalty, result or appeal decision',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('ruling-decided-by'),
          controller: decidedBy,
          decoration: const InputDecoration(
            labelText: 'Decided by',
            hintText: 'TD ID or name',
          ),
        ),
        const SizedBox(height: 16),
        Text(appealDeadlineNote, style: muted),
        const SizedBox(height: 4),
        Text(usChessAppealNote, style: muted),
        const SizedBox(height: 16),
        if (entries.isEmpty)
          Text('Nothing logged yet.', style: muted)
        else
          for (final entry in entries) ...[
            const Divider(height: 24),
            Text(
              [
                rulingKinds['${entry['kind']}'] ?? '${entry['kind']}',
                if ((entry['round'] as num? ?? 0) > 0)
                  'round ${entry['round']}',
                if (sectionName(entry['section']).isNotEmpty)
                  sectionName(entry['section']),
                if ('${entry['at'] ?? ''}'.isNotEmpty)
                  historyTime('${entry['at']}'),
              ].join(' · '),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (entry['players'] case final List<dynamic> ids
                when ids.isNotEmpty)
              Text(ids.map(name).join('; '), style: muted),
            const SizedBox(height: 4),
            SelectableText('${entry['text'] ?? ''}'),
            if ('${entry['outcome'] ?? ''}'.trim().isNotEmpty)
              Text('Outcome: ${entry['outcome']}', style: muted),
            if ('${entry['decidedBy'] ?? ''}'.trim().isNotEmpty)
              Text('Decided by ${entry['decidedBy']}', style: muted),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: ValueKey('remove-ruling-${entry['id']}'),
                onPressed: () {
                  try {
                    c.removeRuling('${entry['id']}');
                  } catch (e) {
                    setState(() => error = plainMessage(e));
                  }
                },
                child: const Text('Remove'),
              ),
            ),
          ],
      ],
    );
  }
}
