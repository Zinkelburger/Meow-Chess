import '../application/member_lookup.dart';
import '../domain/fide.dart';
import '../domain/fixed_schedule.dart';
import '../domain/tiebreaks.dart';
import 'pane_controls.dart';
import 'select.dart';
import 'package:flutter/foundation.dart' show kIsWeb, mapEquals;
import 'package:flutter/material.dart';
import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/us_chess.dart';
import '../domain/member_observation.dart';
import 'help_panel.dart' show HelpPanel, settingsArticle;
import 'history_panel.dart' show historyTime;
import '../infrastructure/member_directory.dart';
import 'member_identity_lookup.dart';
import 'panels.dart' show Dock, DockController, HeldOpenNote, SavesOnLeave;
import 'side_panel.dart';
import 'drafts.dart';
import 'workspace_actions.dart';
import 'workspace_status.dart' show showUndoNotice;
import 'theme.dart';

/// Event details, docked at the right like a player.
/// Workspace-state key naming the field or group the event panel should
/// show when it opens next; `tiebreaks` is the Standings group.
const eventPanelFocusKey = 'event-panel-focus';

/// One short line under a time control as it is typed: how US Chess rates
/// it, or what a missing delay comes to. Blank while it cannot be read, so
/// the line keeps its place.
String timeControlNote(String text) {
  if (text.trim().isEmpty) return '';
  try {
    final control = TimeControl.parse(text);
    final category = control.category?.label;
    if (category == null) return 'Not a ratable time control';
    if (control.bonusKind != null) return category;
    return '${category.split(' ').first} · no delay stated: '
        'd${recommendedDelaySeconds(control)} applies, d0 for none';
  } on TournamentException {
    return '';
  }
}

class EventPanel extends StatefulWidget {
  const EventPanel({
    required this.controller,
    required this.onClose,
    this.initialField,
    this.backLabel,
    this.identityLookup = fetchMembership,
    this.memberSearch = searchMembers,
    super.key,
  });
  final TournamentController controller;
  final VoidCallback onClose;
  final String? initialField;

  /// Set when the panel was opened from another one, which Close returns to.
  final String? backLabel;
  final MemberLookup identityLookup;
  final Future<List<MemberObservation>> Function(String) memberSearch;
  @override
  State<EventPanel> createState() => EventPanelState();
}

class EventPanelState extends State<EventPanel> with SavesOnLeave {
  static const _fields = [
    ('name', 'Event name', 1),
    ('date', 'First day', 1),
    ('endDate', 'Last day', 1),
    ('time', 'Time control', 1),
    ('venue', 'Venue', 1),
    ('city', 'City', 1),
    ('state', 'State', 1),
    ('zip', 'ZIP', 1),
    ('td', 'Chief TD US Chess ID', 1),
    ('atd', 'Assistant chief TD US Chess ID', 1),
    ('otherTds', 'Other TDs', 1),
    ('affiliate', 'Affiliate ID', 1),
    ('policy', 'Announced conditions', 3),
    ('notes', 'Notes', 4),
    ('chiefArbiter', 'Chief arbiter', 1),
    ('chiefArbiterId', 'Chief arbiter FIDE ID', 1),
    ('deputy1', 'Deputy arbiter', 1),
    ('deputy1Id', 'Deputy arbiter FIDE ID', 1),
    ('deputy2', 'Second deputy arbiter', 1),
    ('deputy2Id', 'Second deputy FIDE ID', 1),
    ('federation', 'Federation (3 letters)', 1),
  ];

  /// FIDE registration fields, shown under their own heading once a
  /// section is FIDE rated.
  static const _fideFields = {
    'chiefArbiter',
    'chiefArbiterId',
    'deputy1',
    'deputy1Id',
    'deputy2',
    'deputy2Id',
    'federation',
  };
  final text = {for (final f in _fields) f.$1: TextEditingController()};
  String? error;

  /// The field that kept the last edit from being saved, and why.
  FieldProblem? problem;
  late FormDraft draft;
  final fieldFocus = <String, FocusNode>{};
  static const _tiebreaksPref = 'event-panel-group-tiebreaks';

  /// The directors and the affiliate are for the US Chess report, and left
  /// out of an event no section of which is US Chess rated (a FIDE-only
  /// event).
  bool get usChessRated =>
      c.event!.sections.isEmpty ||
      c.event!.sections.any((s) => !s.unrated) ||
      c.event!.tdId.isNotEmpty;

  /// The Tie-breaks group: closed unless the TD opened it before or asked
  /// for it (the section panel's link).
  bool tiebreaksOpen = false;

  /// Deputies are optional for FIDE registration: folded unless recorded
  /// or asked for.
  late bool deputiesOpen =
      c.event!.fide.deputies.isNotEmpty ||
      (widget.initialField?.startsWith('deput') ?? false);

  bool get fideSections =>
      hasFideSection(c.event!) || c.event!.fideTiebreaks.isNotEmpty;

  /// Sections ranked under US Chess rules (any that are not FIDE rated).
  bool get usChessSections =>
      c.event!.sections.isEmpty ||
      c.event!.sections.any((s) => !s.fideRated) ||
      c.event!.tiebreaks.isNotEmpty;
  TournamentController get c => widget.controller;
  Map<String, String> get values => text.map((k, v) => MapEntry(k, v.text));
  bool get dirty => !mapEquals(values, stored);

  Map<String, String> get stored {
    final e = c.event!;
    final deputies = e.fide.deputies;
    FideOfficial deputy(int i) =>
        i < deputies.length ? deputies[i] : const FideOfficial();
    return {
      'chiefArbiter': e.fide.chiefArbiter.name,
      'chiefArbiterId': e.fide.chiefArbiter.id,
      'deputy1': deputy(0).name,
      'deputy1Id': deputy(0).id,
      'deputy2': deputy(1).name,
      'deputy2Id': deputy(1).id,
      'federation': e.fide.federation,
      'name': e.name,
      'date': e.date,
      'endDate': e.endDate,
      'time': e.timeControl,
      'venue': e.venue,
      'city': e.city,
      'state': e.state,
      'zip': e.zip,
      'td': e.tdId,
      'atd': e.assistantTdId,
      'otherTds': e.otherTdIds,
      'affiliate': e.affiliateId,
      'policy': e.policy,
      'notes': e.notes,
    };
  }

  void load() {
    final shown = stored;
    for (final e in text.entries) {
      e.value.text = shown[e.key]!;
    }
    error = null;
    problem = null;
  }

  @override
  void initState() {
    super.initState();
    load();
    draft = FormDraft(c.workspaceState, 'draft-event', text, stored);
    // A section panel's "Tie-breaks · Event details" link asks for the
    // Standings group through the workspace state, since the panel opens
    // from the workspace rather than from that link.
    final requested = c.workspaceState.read(eventPanelFocusKey);
    tiebreaksOpen =
        c.workspaceState.read(_tiebreaksPref) == 'open' ||
        widget.initialField == 'tiebreaks' ||
        requested == 'tiebreaks';
    if (requested != null && requested.isNotEmpty) {
      c.workspaceState.write(eventPanelFocusKey, '');
    }
    focusField(
      widget.initialField ??
          (requested != null && requested.isNotEmpty ? requested : 'name'),
    );
  }

  @override
  void didUpdateWidget(EventPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    draft.reconcile(stored);
  }

  @override
  void dispose() {
    draft.dispose();
    for (final node in fieldFocus.values) {
      node.dispose();
    }
    for (final t in text.values) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  bool get unsaved => c.event != null && draft.dirty;

  /// Closing saves the edit, and says so with Undo.
  @override
  bool saveEdit() {
    final revision = c.event!.revision;
    if (!commit()) return false;
    if (c.event!.revision != revision) {
      showUndoNotice(context, c, 'Saved the event details.');
    }
    return true;
  }

  /// The close button and Esc: save first, and stay open on a problem.
  void close() {
    if (saveBeforeLeaving()) widget.onClose();
  }

  void edited() => setState(() {
    heldOpen = false;
    error = null;
    problem = null;
  });

  void discard() {
    draft.reset(stored);
    setState(() {
      load();
      heldOpen = false;
    });
  }

  /// Saves pending edits. Returns false and shows why if invalid.
  bool commit() {
    try {
      final v = draft.prepareSave(
        stored,
        labels: {for (final field in _fields) field.$1: field.$2},
      );
      if (!draft.dirty) return true;
      if (v['name']!.trim().isEmpty) {
        throw const FieldProblem('name', 'Enter the event name.');
      }
      if (!isEventDate(v['date']!)) {
        throw const FieldProblem('date', 'Use a valid YYYY-MM-DD date.');
      }
      final end = v['endDate']!.trim();
      if (end.isNotEmpty &&
          (!isEventDate(end) || end.compareTo(v['date']!) < 0)) {
        throw const FieldProblem(
          'endDate',
          'The last day must be a YYYY-MM-DD date on or after the first.',
        );
      }
      // Only fields being changed are checked, so an older event with an
      // unusual value can still be edited.
      final td = v['td']!.trim(),
          affiliate = v['affiliate']!.trim().toUpperCase();
      if (td != c.event!.tdId && td.isNotEmpty && !isMemberId(td)) {
        throw const FieldProblem(
          'td',
          'The chief TD\'s US Chess ID has eight digits.',
        );
      }
      final atd = v['atd']!.trim(),
          others = otherTdList(v['otherTds']!).join(', ');
      if (atd != c.event!.assistantTdId && atd.isNotEmpty && !isMemberId(atd)) {
        throw const FieldProblem(
          'atd',
          'The assistant chief TD\'s US Chess ID has eight digits.',
        );
      }
      if (others != c.event!.otherTdIds) {
        if (otherTdProblem(others) case final problem?) {
          throw FieldProblem('otherTds', problem);
        }
      }
      // Checked like a section's time control, and only when changed.
      final time = v['time']!.trim();
      if (time.isNotEmpty && time != c.event!.timeControl.trim()) {
        try {
          TimeControl.parse(time);
        } on TournamentException catch (e) {
          throw FieldProblem('time', e.message);
        }
      }
      if (affiliate != c.event!.affiliateId &&
          affiliate.isNotEmpty &&
          !isAffiliateId(affiliate)) {
        throw const FieldProblem(
          'affiliate',
          'Affiliate IDs are the letter A and seven digits, like A6012345.',
        );
      }
      for (final key in ['chiefArbiterId', 'deputy1Id', 'deputy2Id']) {
        final id = v[key]!.trim();
        if (id.isNotEmpty && id != stored[key] && !isFideId(id)) {
          throw FieldProblem(
            key,
            'A FIDE ID is digits only (${_fields.firstWhere((f) => f.$1 == key).$2}).',
          );
        }
      }
      final federation = v['federation']!.trim().toUpperCase();
      if (federation.isNotEmpty && !isFederationCode(federation)) {
        throw const FieldProblem(
          'federation',
          'The federation is a three-letter FIDE code, like USA.',
        );
      }
      final fide = FideRegistration(
        federation: federation,
        chiefArbiter: FideOfficial(
          name: v['chiefArbiter']!.trim(),
          id: v['chiefArbiterId']!.trim(),
        ),
        deputies: [
          for (final n in [1, 2])
            if (FideOfficial(
                  name: v['deputy$n']!.trim(),
                  id: v['deputy${n}Id']!.trim(),
                )
                case final d when !d.isEmpty)
              d,
          // The panel edits two deputies; more (from automation) are kept.
          ...c.event!.fide.deputies.skip(2),
        ],
      );
      c.change(
        'Edit event details',
        c.event!.copy(
          fide: fide,
          name: v['name']!.trim(),
          date: v['date'],
          endDate: end,
          timeControl: time,
          venue: v['venue'],
          city: v['city']!.trim(),
          state: v['state']!.trim().toUpperCase(),
          zip: v['zip']!.trim(),
          tdId: td,
          assistantTdId: atd,
          otherTdIds: others,
          affiliateId: affiliate,
          policy: v['policy'],
          notes: v['notes'],
        ),
      );
      // Reload so normalized values (such as a capitalized affiliate ID)
      // show as saved.
      draft.reset(stored);
      setState(() {
        load();
        heldOpen = false;
      });
      return true;
    } on FieldProblem catch (e) {
      setState(() {
        error = null;
        problem = e;
        if (e.field.startsWith('deputy')) deputiesOpen = true;
      });
      focusField(e.field);
      return false;
    } catch (e) {
      setState(() {
        problem = null;
        error = plainMessage(e);
      });
      return false;
    }
  }

  FocusNode focusOf(String field) =>
      fieldFocus.putIfAbsent(field, () => FocusNode(debugLabel: field));

  /// Puts the cursor in [field] and brings it into view. The export page
  /// asks for the deputies as one thing; that is the first one's name.
  void focusField(String field) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = fieldFocus[field == 'deputies' ? 'deputy1' : field];
      if (node == null) return;
      // Around a control that is not a field: the control takes the focus.
      (node.canRequestFocus ? node : node.traversalDescendants.firstOrNull)
          ?.requestFocus();
      if (node.context case final target?) {
        Scrollable.ensureVisible(target, alignment: 0.25);
      }
    });
  }

  /// Lets [focusField] reach [child], which holds the focus itself.
  Widget reachable(String field, Widget child) => Focus(
    focusNode: focusOf(field),
    canRequestFocus: false,
    skipTraversal: true,
    child: child,
  );

  String? problemWith(String key) =>
      problem?.field == key ? problem!.message : null;

  /// One of [_fields]. [label] is for a field whose heading already says
  /// whose it is; [problemBelow] for one too narrow to hold its problem,
  /// which [together] then writes under it.
  Widget field(
    String key, {
    String? label,
    String? hint,
    String? helper,
    bool problemBelow = false,
    TextCapitalization capitals = TextCapitalization.none,
  }) {
    final (_, name, lines) = _fields.firstWhere((f) => f.$1 == key);
    final problem = problemWith(key);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: TextField(
        key: ValueKey('event-$key'),
        controller: text[key],
        focusNode: focusOf(key),
        maxLines: lines,
        textCapitalization: capitals,
        decoration: InputDecoration(
          labelText: label ?? name,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 2,
          alignLabelWithHint: lines > 1,
          errorText: problemBelow ? null : problem,
          error: problemBelow && problem != null
              ? const SizedBox.shrink()
              : null,
          errorMaxLines: 6,
        ),
        onChanged: (_) => edited(),
        onEditingComplete: keepCursor,
        onSubmitted: (_) => commit(),
      ),
    );
  }

  /// Short fields sharing a row, each as wide as given or, given null, as
  /// what is left. A problem is a whole sentence under the row. At large
  /// text the fields would clip, so they stand under each other.
  Widget together(List<(String, double?, String?)> fields) {
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final (key, _, hint) in fields) field(key, hint: hint)],
      );
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, (key, width, hint)) in fields.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              if (width == null)
                Expanded(child: field(key, hint: hint, problemBelow: true))
              else
                SizedBox(
                  width: width,
                  child: field(key, hint: hint, problemBelow: true),
                ),
            ],
          ],
        ),
        for (final (key, _, _) in fields)
          if (problemWith(key) case final problem?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  problem,
                  key: ValueKey('event-$key-problem'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ),
      ],
    );
  }

  /// The settings that are not this event's: they used to stand here.
  void openSettings(DockController dock) => dock.show(
    'help',
    HelpPanel(controller: c, onClose: dock.close, articleId: settingsArticle),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    const role = TextStyle(fontWeight: FontWeight.w600);
    Widget heading(String label, {double top = 24}) => Padding(
      padding: EdgeInsets.only(top: top, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(label, style: Theme.of(context).textTheme.titleMedium),
      ),
    );
    final time = text['time']!.text;
    final dock = Dock.maybeOf(context);
    final showFide =
        hasFideSection(c.event!) ||
        !c.event!.fide.isEmpty ||
        _fideFields.any(draft.isEdited);
    return SidePanel(
      title: 'Event details',
      onClose: close,
      backLabel: widget.backLabel,
      // Always in reach, however far down the form the typing is.
      footer: [
        DraftStatus(
          draft: draft,
          pending: 'Not saved yet · saves when this panel closes',
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(error!, style: TextStyle(color: colors.error)),
          ),
        if (heldOpen)
          HeldOpenNote(
            key: const ValueKey('event-held'),
            field: problem == null
                ? null
                : _fields
                      .firstWhere((f) => f.$1 == problem!.field)
                      .$2
                      .split(' (')
                      .first,
          ),
        // Greyed until something is typed, so nothing moves when it is.
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('save-event'),
              onPressed: dirty ? commit : null,
              child: const Text('Save'),
            ),
            TextButton(
              onPressed: dirty ? discard : null,
              child: const Text('Discard draft'),
            ),
          ],
        ),
      ],
      children: [
        heading('Event', top: 0),
        field('name'),
        together(const [
          ('date', null, 'YYYY-MM-DD'),
          ('endDate', null, 'YYYY-MM-DD'),
        ]),
        field('time'),
        // Always a line here, so typing a time control moves nothing.
        Padding(
          key: delayHint(time) == null
              ? null
              : const ValueKey('event-time-hint'),
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            timeControlNote(time),
            style: muted.copyWith(fontSize: 12),
          ),
        ),
        heading('Place', top: 16),
        field('venue'),
        together(const [
          ('city', null, null),
          ('state', 68, null),
          ('zip', 80, null),
        ]),
        if (usChessRated) ...[
          heading('Directors', top: 16),
          for (final key in ['td', 'atd']) ...[
            field(key, hint: 'ID or name to search'),
            MemberIdentityLookup(
              key: ValueKey('event-identity-$key'),
              id: text[key]!,
              lookup: (id) => widget.identityLookup(id),
              search: widget.memberSearch,
              onSelected: (member) {
                text[key]!.text = member.id;
                edited();
              },
            ),
          ],
          field('otherTds', helper: 'US Chess IDs, separated by commas'),
          field('affiliate'),
        ],
        heading('Notes', top: 16),
        field('policy'),
        field('notes'),
        // FIDE registration, shown once a section is FIDE rated: short
        // labels under each role so nothing clips at large text.
        if (showFide) ...[
          heading('FIDE'),
          Text('Chief arbiter', style: role),
          field(
            'chiefArbiter',
            label: 'Name',
            capitals: TextCapitalization.words,
          ),
          field('chiefArbiterId', label: 'FIDE ID'),
          field(
            'federation',
            label: 'Event federation (3 letters)',
            capitals: TextCapitalization.characters,
          ),
          DisclosureGroup(
            key: const ValueKey('group-deputies'),
            headerKey: const ValueKey('event-group-deputies'),
            title: 'Deputy arbiters',
            open: deputiesOpen,
            onToggle: () => setState(() => deputiesOpen = !deputiesOpen),
            summary: [
              for (final n in ['deputy1', 'deputy2'])
                if (text[n]!.text.trim().isNotEmpty) text[n]!.text.trim(),
            ].join(', ').ifEmpty('None'),
            children: [
              for (final n in [1, 2]) ...[
                Text(n == 1 ? 'First deputy' : 'Second deputy', style: role),
                field(
                  'deputy$n',
                  label: 'Name',
                  capitals: TextCapitalization.words,
                ),
                field('deputy${n}Id', label: 'FIDE ID'),
              ],
            ],
          ),
        ],
        heading('Standings'),
        reachable(
          'tiebreaks',
          DisclosureGroup(
            key: const ValueKey('group-tiebreaks'),
            headerKey: const ValueKey('event-group-tiebreaks'),
            title: 'Tie-breaks',
            open: tiebreaksOpen,
            onToggle: () => setState(() {
              tiebreaksOpen = !tiebreaksOpen;
              c.workspaceState.write(
                _tiebreaksPref,
                tiebreaksOpen ? 'open' : 'closed',
              );
            }),
            summary: [
              if (usChessSections)
                c.event!.useTiebreaks
                    ? TiebreakOrderEditor.summary(c.event!, fide: false)
                    : 'Off · ties share a place',
              if (fideSections)
                'FIDE: ${TiebreakOrderEditor.summary(c.event!, fide: true)}',
            ].join(' · '),
            children: [
              if (usChessSections) ...[
                PlainCheckRow(
                  key: const ValueKey('event-use-tiebreaks'),
                  title: Text(
                    fideSections
                        ? 'Break ties in US Chess sections'
                        : 'Break ties',
                  ),
                  subtitle: Text(
                    c.event!.useTiebreaks
                        ? 'Standings rank tied players by this order.'
                        : 'Tied players share a place.',
                    style: muted,
                  ),
                  value: c.event!.useTiebreaks,
                  onChanged: (value) {
                    FocusScope.of(context).unfocus();
                    try {
                      c.change(
                        'Change standings ranking',
                        c.event!.copy(useTiebreaks: value),
                      );
                      setState(() {});
                    } catch (e) {
                      setState(() => error = plainMessage(e));
                    }
                  },
                ),
                if (c.event!.useTiebreaks)
                  TiebreakOrderEditor(
                    controller: c,
                    onError: (message) => setState(() => error = message),
                  ),
              ],
              if (fideSections) ...[
                Padding(
                  padding: EdgeInsets.only(
                    top: usChessSections ? 20 : 4,
                    bottom: 4,
                  ),
                  child: Text(
                    'FIDE-rated sections',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Always break ties, in this order.',
                    style: muted,
                  ),
                ),
                TiebreakOrderEditor(
                  key: const ValueKey('event-fide-tiebreaks'),
                  controller: c,
                  fide: true,
                  onError: (message) => setState(() => error = message),
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
        heading('Reporting'),
        // Chapter 10: online events are rated under the online categories
        // and are never dual-rated; the rating preflight says so.
        reachable(
          'online',
          PlainCheckRow(
            key: const ValueKey('event-online'),
            title: const Text('Online event'),
            subtitle: Text(
              'Played online. Uses the online ratings only.',
              style: muted,
            ),
            value: c.event!.online,
            onChanged: (value) {
              FocusScope.of(context).unfocus();
              try {
                c.change(
                  value
                      ? 'Mark as online event'
                      : 'Mark as over-the-board event',
                  c.event!.copy(online: value),
                );
                setState(() {});
              } catch (e) {
                setState(() => error = plainMessage(e));
              }
            },
          ),
        ),
        // Where a director who set them here before looks for them.
        Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          child: Text(
            'The default rating type and the US Chess API key are the same '
            'for every event. They are in Help.',
            style: muted,
          ),
        ),
        if (dock != null)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const ValueKey('event-settings'),
              onPressed: () => openSettings(dock),
              child: const Text('Settings for every event'),
            ),
          ),
      ],
    );
  }
}

/// Backups and copies of the event file, opened from the status bar.
class BackupsPanel extends StatefulWidget {
  const BackupsPanel({
    required this.controller,
    required this.onClose,
    super.key,
  });
  final TournamentController controller;
  final VoidCallback onClose;

  @override
  State<BackupsPanel> createState() => _BackupsPanelState();
}

class _BackupsPanelState extends State<BackupsPanel> {
  String? savedCopy;
  bool savingCopy = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller,
        e = c.event!,
        colors = Theme.of(context).colorScheme;
    final actions = WorkspaceActions(context, c);
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    final last = c.repository.readPreference('lastBackup')?.split('|');
    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    );
    return SidePanel(
      title: 'Backups',
      onClose: widget.onClose,
      children: [
        Text(
          kIsWeb
              ? 'Changes save in this browser as you work. Clearing the browser\'s site data deletes them, so download a copy after each round. A copy opens in the desktop app too.'
              : 'Changes save as you work. A backup folder gets a full copy when a round is posted, when its last result is in, and about once a minute while results are entered; a USB stick is ideal.',
          style: muted,
        ),
        if (c.backupWarning != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              c.backupWarning!,
              style: TextStyle(color: colors.error),
            ),
          ),
        // A browser cannot write to a folder; copies are downloads instead.
        if (!kIsWeb) ...[
          heading('Backup folder'),
          Text(
            e.backupFolder.isEmpty
                ? 'None chosen.'
                : [
                    e.backupFolder,
                    if (last != null && last.length > 2)
                      'Last copy ${historyTime(last[2])}, revision ${last.first} (now ${e.revision})'
                    else if (last != null)
                      'Last copy at revision ${last.first} (now ${e.revision})',
                  ].join('\n'),
            style: muted,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: actions.chooseBackupFolder,
                child: Text(
                  e.backupFolder.isEmpty ? 'Choose folder…' : 'Change folder…',
                ),
              ),
              if (e.backupFolder.isNotEmpty) ...[
                OutlinedButton(
                  onPressed: c.secondaryBackup,
                  child: const Text('Back up now'),
                ),
                TextButton(
                  onPressed: actions.clearBackupFolder,
                  child: const Text('Stop backups'),
                ),
              ],
            ],
          ),
        ],
        heading('Copies'),
        if (savedCopy != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: SelectableText(
                kIsWeb ? 'Downloaded $savedCopy' : 'Copy saved to $savedCopy',
                style: muted,
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: savingCopy
                  ? null
                  : () async {
                      setState(() => savingCopy = true);
                      final path = await actions.saveCopy();
                      if (!mounted) return;
                      setState(() {
                        savingCopy = false;
                        if (path != null) savedCopy = path;
                      });
                    },
              child: Text(
                savingCopy
                    ? 'Saving copy…'
                    : kIsWeb
                    ? 'Download copy'
                    : 'Save copy…',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Rule 34B (US Chess) or C.07 (FIDE): the announced tie-break order,
/// edited in place with undo. The order reads as a short numbered list;
/// methods are added from one select, moved up or down, or removed. An
/// empty list is the default order for each section's format.
class TiebreakOrderEditor extends StatelessWidget {
  const TiebreakOrderEditor({
    required this.controller,
    required this.onError,
    this.fide = false,
    super.key,
  });
  final TournamentController controller;
  final ValueChanged<String> onError;

  /// Edits the FIDE (C.07) order of the FIDE-rated sections instead of the
  /// US Chess rule 34 order.
  final bool fide;

  /// The order a TD sees and edits: the announced list, or the default for
  /// the event's first section format.
  static List<String> shownOrder(Event e, {required bool fide}) {
    final chosen = fide ? e.fideTiebreaks : e.tiebreaks;
    if (chosen.isNotEmpty) return chosen;
    final format =
        e.sections
            .where((s) => !fide || s.fideRated)
            .map(pairingFormat)
            .firstOrNull ??
        Format.swiss;
    return [
      for (final m
          in fide ? defaultFideTiebreaks(format) : defaultTiebreaks(format))
        m.code,
    ];
  }

  /// The closed summary: "Default order" or the methods' short names.
  static String summary(Event e, {required bool fide}) {
    final chosen = fide ? e.fideTiebreaks : e.tiebreaks;
    if (chosen.isEmpty) return fide ? 'Suggested order' : 'US Chess default';
    final names = [for (final c in chosen) tiebreakMethod(c)?.short ?? c];
    return names.length <= 3
        ? names.join(', ')
        : '${names.take(3).join(', ')} +${names.length - 3}';
  }

  void apply(BuildContext context, List<String> next) {
    FocusScope.of(context).unfocus();
    try {
      final e = controller.event!;
      controller.change(
        fide ? 'Change FIDE tie-break order' : 'Change tie-break order',
        fide ? e.copy(fideTiebreaks: next) : e.copy(tiebreaks: next),
      );
    } catch (err) {
      onError(plainMessage(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = controller.event!;
    final custom = (fide ? e.fideTiebreaks : e.tiebreaks).isNotEmpty;
    final order = shownOrder(e, fide: fide);
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    final prefix = 'event-${fide ? 'fide-' : ''}tiebreak';
    final formats = {
      for (final s in e.sections)
        if (!fide || s.fideRated) pairingFormat(s),
    };
    // The variants of a FIDE method (BH, BH/C1, BH/C1/P…); a US Chess
    // method has none.
    List<TiebreakMethod> variants(String code) {
      final m = tiebreakMethod(code);
      if (!fide || m == null || !m.fide) return const [];
      return [
        for (final v in TiebreakMethod.values)
          if (v.fide && v.base == m.base) v,
      ];
    }

    void move(int from, int to) {
      final next = [...order]..insert(to, order[from]);
      next.removeAt(from < to ? from : from + 1);
      apply(context, next);
    }

    Widget icon(IconData glyph, String tip, VoidCallback? onPressed, Key key) =>
        IconButton(
          key: key,
          icon: Icon(glyph, size: 18),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          onPressed: onPressed,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, code) in order.indexed)
          Container(
            key: ValueKey('$prefix-$i'),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '${i + 1}',
                    style: muted.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: variants(code).length > 1
                      // A FIDE method with modifiers (Cut-1, Median-2,
                      // forfeits as played…) picks its variant in place.
                      ? PlainSelect<String>(
                          key: ValueKey('$prefix-$i-variant'),
                          dense: true,
                          value: code,
                          options: [
                            for (final m in variants(code))
                              if (m.code == code || !order.contains(m.code))
                                SelectOption(m.code, '${m.label} · ${m.short}'),
                          ],
                          onChanged: (v) => apply(context, [...order]..[i] = v),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: tiebreakLabel(code)),
                                TextSpan(
                                  text:
                                      '  ${tiebreakMethod(code)?.short ?? ''}',
                                  style: muted,
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
                icon(
                  Icons.arrow_upward,
                  'Move ${tiebreakLabel(code)} up',
                  i == 0 ? null : () => move(i, i - 1),
                  ValueKey('$prefix-$i-up'),
                ),
                icon(
                  Icons.arrow_downward,
                  'Move ${tiebreakLabel(code)} down',
                  i == order.length - 1 ? null : () => move(i, i + 2),
                  ValueKey('$prefix-$i-down'),
                ),
                icon(
                  Icons.close,
                  'Remove ${tiebreakLabel(code)}',
                  order.length == 1
                      ? null
                      : () => apply(context, [...order]..removeAt(i)),
                  ValueKey('$prefix-$i-remove'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        PlainSelect<String>(
          key: ValueKey('$prefix-add'),
          label: 'Add a method',
          value: '',
          options: [
            const SelectOption('', 'Choose a method'),
            if (fide)
              // One entry per FIDE method; its row then offers the
              // variants. Adding takes the first variant not yet listed.
              for (final base in {
                for (final m in TiebreakMethod.values)
                  if (m.fide) m.base,
              })
                if (TiebreakMethod.values
                        .where((m) => m.fide && m.base == base)
                        .firstWhere(
                          (m) => !order.contains(m.code),
                          orElse: () => TiebreakMethod.coinFlip,
                        )
                    case final m when m.fide)
                  SelectOption(m.code, '${tiebreakLabel(base)} · $base')
                else
                  for (final m in TiebreakMethod.values)
                    if (!m.fide && !order.contains(m.code))
                      SelectOption(m.code, '${m.label} · ${m.short}'),
          ],
          onChanged: (code) {
            if (code.isNotEmpty) apply(context, [...order, code]);
          },
        ),
        if (custom)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: ValueKey('$prefix-default'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
              ),
              onPressed: () => apply(context, const []),
              child: Text(
                fide ? 'Use the suggested order' : 'Use the US Chess default',
              ),
            ),
          )
        else if (formats.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Each format keeps its own default until you change the order.',
              style: muted,
            ),
          ),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
