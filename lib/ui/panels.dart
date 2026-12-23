import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart' show getDirectoryPath;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../application/diagnostics.dart';
import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/eligibility.dart';
import '../domain/model.dart';
import '../domain/pairing.dart';
import '../domain/prizes.dart' show dollars;
import '../domain/section_placement.dart' show movedOut;
import '../domain/standings.dart';
import '../infrastructure/artifact_save.dart';
import '../infrastructure/browser_download.dart';
import '../infrastructure/event_folder.dart';
import '../infrastructure/pgn_export.dart';
import '../infrastructure/reports.dart';
import '../infrastructure/remembered_printing.dart';
import '../infrastructure/swisssys_export.dart';
import 'pane_controls.dart';
import 'dialogs.dart' show FieldSpec, showFailure;
import 'drafts.dart';
import 'player_format.dart' show halves;
import 'result_format.dart' show pointsText;
import 'section_panel.dart' show hasRoundsField;
import 'select.dart';
import 'side_panel.dart';
import 'theme.dart';
import 'workspace_status.dart' show showUndoNotice;

export 'section_panel.dart' show sectionSettingsPanel;

/// What a direct print is doing, for the workspace's status line.
class PrintStatus {
  const PrintStatus(this.message, {this.sending = false});
  final String message;

  /// Whether the job is still on its way: another print waits for it.
  final bool sending;
}

/// The tool docked at the right of the workspace: one at a time, beside
/// the table it acts on, never over it.
class DockController extends ChangeNotifier {
  DockController({this.tournament});
  final TournamentController? tournament;
  FocusNode? _returnFocus;

  /// Goes to Export, for a panel that says something there needs doing.
  /// Null outside a workspace.
  VoidCallback? onExport;

  /// Redraws a panel whose words depend on what was just ticked or saved on
  /// Export, which are no change to the event.
  void refresh() => notifyListeners();

  /// The direct print in flight or just sent, or null: one at a time, shown
  /// in the workspace's status line.
  final printStatus = ValueNotifier<PrintStatus?>(null);
  bool _disposed = false;

  /// A print may finish after the workspace it started in has closed.
  void reportPrint(PrintStatus? status) {
    if (!_disposed) printStatus.value = status;
  }

  final _leaveGuards = <Object, bool Function()>{};

  /// Lets the form showing now have its say before it is closed or
  /// replaced: [canLeave] saves what the form holds and answers true, or
  /// answers false to stay open on a problem it now shows. [owner] is the
  /// form's state, which calls [clearLeaveGuard] as it is disposed. A page
  /// may hold a form of its own beside the docked one; both are asked.
  void setLeaveGuard(Object owner, bool Function() canLeave) =>
      _leaveGuards[owner] = canLeave;

  /// Withdraws [owner]'s guard; any other form's stays.
  void clearLeaveGuard(Object owner) => _leaveGuards.remove(owner);

  /// Asks the forms showing now to save and go. False means one stays open,
  /// and whatever was about to replace it must not.
  bool canLeave() {
    if (_leaveGuards.isEmpty) return true;
    // A panel can neither save nor show a problem while the tree is being
    // built; what it holds stays its draft.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return true;
    }
    return [
      for (final guard in [..._leaveGuards.values]) guard(),
    ].every((ready) => ready);
  }

  /// Claims the same panel slot for a view's embedded player editor. False
  /// when the panel showing now would not leave.
  bool claim(Object owner) {
    if (id == owner) return true;
    return show(owner, null);
  }

  /// Opens [owner] from inside the panel showing now, as a step away
  /// from it: the opened panel's header names [backLabel], and closing it
  /// brings this panel back, rebuilt from its draft. [onBack] runs just
  /// before it rebuilds, so it can leave word of where to land.
  void detour(Object owner, {required String backLabel, VoidCallback? onBack}) {
    if (id == owner) return;
    final from = (id: id, panel: panel, label: backLabel, onBack: onBack);
    // The panel left behind comes back with its draft, so it is not asked
    // to save first.
    _replace(owner, null);
    if (from.id != null) _back = from;
  }

  ({Object? id, Widget? panel, String label, VoidCallback? onBack})? _back;

  /// Set while a [detour] is showing: what closing it returns to.
  String? get backLabel => _back?.label;

  Widget? panel;

  /// What [panel] is for, so asking for it again toggles it closed.
  Object? id;

  /// Shows [panel] in place of the one showing now. False, changing nothing,
  /// when that one would not leave (see [setLeaveGuard]).
  bool show(Object id, Widget? panel) {
    if (!canLeave()) return false;
    _replace(id, panel);
    return true;
  }

  void _replace(Object id, Widget? panel) {
    if (this.id == null) _returnFocus = FocusManager.instance.primaryFocus;
    _back = null;
    this.id = id;
    this.panel = panel == null || tournament == null
        ? panel
        : _LivePanel(tournament: tournament!, child: panel);
    notifyListeners();
  }

  /// Closes the panel showing now. False, changing nothing, when it would
  /// not leave (see [setLeaveGuard]).
  bool close() {
    if (!canLeave()) return false;
    if (_back case final back?) {
      _back = null;
      back.onBack?.call();
      id = back.id;
      panel = back.panel;
      notifyListeners();
      return true;
    }
    if (id == null) return true;
    id = panel = null;
    notifyListeners();
    final focus = _returnFocus;
    _returnFocus = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A control scrolled away since would take the focus only once it is
      // scrolled back, whatever has it then.
      if (focus != null &&
          (focus.context?.mounted ?? false) &&
          focus.canRequestFocus) {
        focus.requestFocus();
      }
    });
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    printStatus.dispose();
    super.dispose();
  }
}

/// The dock keeps one panel instance, and Flutter never rebuilds an
/// identical widget on its own; rebuild it whenever the event changes so a
/// docked panel never shows stale players, rounds or settings.
class _LivePanel extends StatefulWidget {
  const _LivePanel({required this.tournament, required this.child});
  final Listenable tournament;
  final Widget child;
  @override
  State<_LivePanel> createState() => _LivePanelState();
}

class _LivePanelState extends State<_LivePanel> {
  @override
  void initState() {
    super.initState();
    widget.tournament.addListener(changed);
  }

  @override
  void didUpdateWidget(_LivePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tournament != widget.tournament) {
      oldWidget.tournament.removeListener(changed);
      widget.tournament.addListener(changed);
    }
  }

  @override
  void dispose() {
    widget.tournament.removeListener(changed);
    super.dispose();
  }

  void changed() {
    if (!mounted) return;
    (context as Element).visitChildElements((panel) => panel.markNeedsBuild());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class Dock extends InheritedNotifier<DockController> {
  const Dock({
    required DockController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  /// Null outside a workspace, as in a view mounted on its own.
  static DockController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Dock>()?.notifier;
}

/// A form that saves as it is left: closed, replaced by another panel, or
/// left behind with its page. What cannot be saved keeps it open, showing
/// why. Its close button calls [saveBeforeLeaving] before closing.
mixin SavesOnLeave<W extends StatefulWidget> on State<W> {
  /// Whether the form holds an edit not saved yet.
  bool get unsaved;

  /// Saves the edit. False, with the problem shown, when it cannot be.
  bool saveEdit();

  /// Set when the form was asked to go with an edit it could not save.
  bool heldOpen = false;
  DockController? _dock;

  bool saveBeforeLeaving() {
    if (!mounted || !unsaved) return true;
    final saved = saveEdit();
    if (mounted && heldOpen == saved) setState(() => heldOpen = !saved);
    return saved;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Dock.maybeOf(context);
    if (!identical(next, _dock)) _dock?.clearLeaveGuard(this);
    _dock = next?..setLeaveGuard(this, saveBeforeLeaving);
  }

  @override
  void dispose() {
    _dock?.clearLeaveGuard(this);
    super.dispose();
  }
}

/// Under a form that would not close: what to do about it.
class HeldOpenNote extends StatelessWidget {
  const HeldOpenNote({this.field, super.key});

  /// The field at fault, by its label; null when the message says enough.
  final String? field;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        'These changes are not saved yet. Fix ${field ?? 'the problem'}, or '
        'choose Discard draft to close without them.',
        style: TextStyle(
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

/// Brings the control with [key] into view once the frame is laid out, with
/// the cursor in it when it takes text: the next key goes to the mistake.
void revealKey(Key key) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    BuildContext? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget.key == key) {
        found = e;
        return;
      }
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    if (found case final target?) {
      // What is in view already stays where it is.
      final box = target.findRenderObject();
      final view = Scrollable.maybeOf(target)?.context.findRenderObject();
      final top = box is RenderBox && view is RenderBox
          ? box.localToGlobal(Offset.zero, ancestor: view).dy
          : -1.0;
      if (top < 0 ||
          top + (box! as RenderBox).size.height >
              (view! as RenderBox).size.height) {
        Scrollable.ensureVisible(target, alignment: 0.3);
      }
      void focus(Element e) {
        if (e.widget case EditableText(:final focusNode)) {
          focusNode.requestFocus();
        } else {
          e.visitChildren(focus);
        }
      }

      focus(target as Element);
    }
  });
  // Nothing else may have asked for the frame this waits for.
  WidgetsBinding.instance.scheduleFrame();
}

/// A short form in the side panel. Save applies at once and closes; a
/// problem stays in the panel beside the field that caused it.
class FieldsPanel extends StatefulWidget {
  const FieldsPanel({
    required this.title,
    required this.fields,
    required this.onSave,
    required this.onClose,
    this.values = const {},
    this.currentValues,
    this.description,
    this.saveLabel = 'Save',
    this.controller,
    this.draftKey,
    this.footer = const [],
    this.savedNotice,
    super.key,
  });

  /// What to say, with Undo, when closing the panel saves the edit. Null
  /// for a form whose button is a decision, such as assuming a result:
  /// closing one of those only keeps the draft.
  final String? savedNotice;
  final String title, saveLabel;
  final TournamentController? controller;
  final String? draftKey;
  final String? description;

  /// Actions that belong with these fields but apply on their own.
  final List<Widget> footer;
  final List<FieldSpec> fields;
  final Map<String, String> values;

  /// For editing an existing record, read its latest values at save/discard.
  final Map<String, String> Function()? currentValues;
  final FutureOr<void> Function(Map<String, String>) onSave;
  final VoidCallback onClose;
  @override
  State<FieldsPanel> createState() => _FieldsPanelState();
}

class _FieldsPanelState extends State<FieldsPanel> with SavesOnLeave {
  late final text = {
    for (final f in widget.fields)
      f.key: TextEditingController(
        text: f.options == null || f.options!.containsKey(widget.values[f.key])
            ? widget.values[f.key] ?? ''
            : f.options!.keys.first,
      ),
  };
  FormDraft? draft;
  @override
  void initState() {
    super.initState();
    if (widget.controller != null && widget.draftKey != null) {
      final base = text.map((k, v) => MapEntry(k, v.text));
      draft = FormDraft(
        widget.controller!.workspaceState,
        widget.draftKey!,
        text,
        base,
      );
      for (final f in widget.fields) {
        if (f.options != null && !f.options!.containsKey(text[f.key]!.text)) {
          text[f.key]!.text = base[f.key]!;
        }
      }
    }
  }

  String? error;
  bool busy = false;

  @override
  void dispose() {
    draft?.dispose();
    for (final t in text.values) {
      t.dispose();
    }
    super.dispose();
  }

  /// The values to save, or why they cannot be.
  Map<String, String> validated() {
    final values =
        draft?.prepareSave(
          widget.currentValues?.call() ?? widget.values,
          labels: {for (final f in widget.fields) f.key: f.label},
        ) ??
        text.map((k, v) => MapEntry(k, v.text));
    final missing = widget.fields
        .where((f) => f.required && values[f.key]!.trim().isEmpty)
        .firstOrNull;
    if (missing != null) {
      throw TournamentException('Enter the ${missing.label.toLowerCase()}.');
    }
    return values;
  }

  @override
  bool get unsaved =>
      widget.savedNotice != null && !busy && (draft?.dirty ?? false);

  @override
  bool saveEdit() {
    try {
      final values = validated();
      widget.onSave(values);
      draft!.reset(values);
      showUndoNotice(context, widget.controller!, widget.savedNotice!);
      return true;
    } catch (e) {
      setState(() => error = plainMessage(e));
      return false;
    }
  }

  Future<void> save() async {
    if (busy) return;
    try {
      final values = validated();
      setState(() => busy = true);
      await widget.onSave(values);
      if (!mounted) {
        // The fields are disposed; only the stored draft is left to clear.
        draft?.clear();
        return;
      }
      draft?.reset(values);
      widget.onClose();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = plainMessage(e);
          busy = false;
        });
      }
    }
  }

  void discard() {
    try {
      draft?.reset(widget.currentValues?.call() ?? widget.values);
      setState(() => error = null);
    } catch (e) {
      setState(() => error = plainMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final firstTextField = widget.fields
        .where((f) => f.options == null && !f.checkbox)
        .firstOrNull;
    return SidePanel(
      title: widget.title,
      onClose: () {
        if (saveBeforeLeaving()) widget.onClose();
      },
      children: [
        if (widget.description != null) ...[
          Text(
            widget.description!,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
        ],
        for (final f in widget.fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: f.checkbox
                ? PlainCheckRow(
                    key: ValueKey('field-${f.key}'),
                    title: Text(f.label),
                    value: text[f.key]!.text == 'true',
                    onChanged: !f.enabled
                        ? null
                        : (value) =>
                              setState(() => text[f.key]!.text = '$value'),
                  )
                : f.options != null
                ? PlainSelect<String>(
                    key: ValueKey('field-${f.key}'),
                    value: text[f.key]!.text,
                    label: f.label,
                    options: [
                      for (final o in f.options!.entries)
                        SelectOption(o.key, o.value),
                    ],
                    onChanged: !f.enabled
                        ? null
                        : (v) => setState(() => text[f.key]!.text = v),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: ValueKey('field-${f.key}'),
                        controller: text[f.key],
                        autofocus: f == firstTextField,
                        maxLines: f.lines,
                        decoration: InputDecoration(
                          labelText: f.label,
                          alignLabelWithHint: f.lines > 1,
                        ),
                        onChanged: f.note == null
                            ? null
                            : (_) => setState(() {}),
                        onEditingComplete: keepCursor,
                        onSubmitted: (_) => save(),
                      ),
                      if (f.note?.call(text[f.key]!.text) case final note?)
                        Padding(
                          key: ValueKey('field-note-${f.key}'),
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            note,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(error!, style: TextStyle(color: colors.error)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            children: [
              // The label stays while saving, so Discard draft beside it
              // does not move.
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(widget.saveLabel),
              ),
              if (draft != null)
                TextButton(
                  onPressed: busy ? null : discard,
                  child: const Text('Discard draft'),
                ),
            ],
          ),
        ),
        // Under the buttons, so the first keystroke moves nothing.
        if (draft != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DraftStatus(
              draft: draft!,
              pending: widget.savedNotice == null
                  ? 'Not applied yet · kept as a draft'
                  : 'Not saved yet · saves when this panel closes',
            ),
          ),
        ...widget.footer,
      ],
    );
  }
}

/// Makes one section of two or more. The director picks the sections,
/// then which way they go: each choice is a whole outcome ("U1800 into
/// Open", "Open into U1800"), and the section the players go into keeps
/// its name and settings.
///
/// A section left with no rounds of its own goes with its players; one
/// with played rounds keeps those rounds. Pairings nobody has played yet
/// are discarded and the combined section is paired again, in one step.
///
/// The button stands at the foot of the panel, under the line saying what
/// it will do or why it cannot, so neither moves as sections are ticked.
class CombinePanel extends StatefulWidget {
  const CombinePanel({
    required this.controller,
    required this.onClose,
    this.sectionIds = const [],
    this.onCombined,
    super.key,
  });
  final TournamentController controller;

  /// The sections ticked to start with: the one Combine was opened from,
  /// though not necessarily the one that moves, or those with too few
  /// players. Empty when it was opened for the event as a whole.
  final List<String> sectionIds;
  final VoidCallback onClose;

  /// Closes the panel after combining, given the section the players went
  /// to; [onClose] when null.
  final ValueChanged<String>? onCombined;
  @override
  State<CombinePanel> createState() => _CombinePanelState();
}

class _CombinePanelState extends State<CombinePanel> {
  /// The sections ticked to become one, by ID.
  late final chosen = {...widget.sectionIds};

  /// The section the director said everyone goes into; null while the
  /// panel's own suggestion ([suggested]) stands.
  String? keep;
  final reason = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  /// Rounds of [s] that stay once its unplayed pairings are discarded.
  static int played(Section s) => s.rounds.length - unplayedRounds(s);

  /// The sections there are to combine: not one whose players have already
  /// gone into another.
  static List<Section> offered(Event e) => [
    for (final s in e.sections)
      if (!movedOut(s)) s,
  ];

  /// The sections to combine, in tab order. With only two sections there
  /// is nothing to tick: it is those two.
  List<Section> picked(Event e) {
    final all = offered(e);
    return [
      for (final s in all)
        if (all.length == 2 || chosen.contains(s.id)) s,
    ];
  }

  /// How many players of the other [picked] sections [into] would not
  /// take: rated outside its announced range, or too low to play up into
  /// it. Set up lists the same players under Players to check. The others
  /// are left out of the ladder that rule reads, as they are once combined.
  static int outOfRange(Event e, List<Section> picked, Section into) {
    final gone = {
      for (final s in picked)
        if (s.id != into.id) s.id,
    };
    final after = e.copy(
      sections: [
        for (final s in e.sections)
          if (!gone.contains(s.id)) s,
      ],
    );
    return [
      for (final s in picked)
        if (s.id != into.id)
          for (final id in s.players)
            if (eligibilityProblem(after, e.player(id), into) != null) id,
    ].length;
  }

  /// The way to combine that the panel offers first: into the section
  /// whose rating range takes the most of the others' players (an Open
  /// before a U1800), then the larger section, then the one Combine was
  /// not opened from.
  Section suggested(Event e, List<Section> picked) {
    var best = picked.first;
    for (final s in picked.skip(1)) {
      final a = outOfRange(e, picked, s), b = outOfRange(e, picked, best);
      if (a != b) {
        if (a < b) best = s;
      } else if (s.players.length != best.players.length) {
        if (s.players.length > best.players.length) best = s;
      } else if (widget.sectionIds.contains(best.id)) {
        best = s;
      }
    }
    return best;
  }

  /// The section everyone goes into, or null until two are picked.
  Section? target(Event e, List<Section> picked) => picked.length < 2
      ? null
      : picked.where((s) => s.id == keep).firstOrNull ?? suggested(e, picked);

  void toggle(Section s, bool on) => setState(() {
    on ? chosen.add(s.id) : chosen.remove(s.id);
    if (!chosen.contains(keep)) keep = null;
    error = null;
  });

  Future<void> combine() async {
    if (busy) return;
    final c = widget.controller;
    // The sections as they are now, not as they were when the panel last
    // built.
    final sections = picked(c.event!), into = target(c.event!, sections);
    if (into == null) return;
    final sources = sections.where((s) => s.id != into.id).toList();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final (:paired, :problem) = await c.combineSections(
        [for (final s in sources) s.id],
        into.id,
        reason: reason.text,
      );
      if (!mounted) return;
      final now = c.event!.sections;
      final removed = [
        for (final s in sources)
          if (!now.any((x) => x.id == s.id)) s.name,
      ];
      showUndoNotice(
        context,
        c,
        [
          'Combined ${nameList([for (final s in sources) s.name])} into '
              '${into.name}${removed.isEmpty ? '' : ' and removed the empty '
                        '${nameList(removed)} ${removed.length == 1 ? 'tab' : 'tabs'}'}.',
          if (paired)
            'Round ${now.firstWhere((s) => s.id == into.id).rounds.length} '
                'is paired again with everyone.',
          if (problem != null)
            'The old pairings are gone, but new ones could not be made: '
                '$problem',
        ].join(' '),
      );
      (widget.onCombined ?? (_) => widget.onClose())(into.id);
    } catch (e) {
      if (mounted) setState(() => error = plainMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// The settings everyone plays under when [into] is the section kept,
  /// for the line under that choice.
  String settings(Event e, List<Section> picked, Section into) {
    final afterPlay = picked.any((s) => played(s) > 0);
    final format = afterPlay ? Format.swiss : into.format;
    final range = ratingRangeText(into);
    final out = outOfRange(e, picked, into);
    return [
      format.label,
      if (hasRoundsField(format) && !into.roundsUnset)
        '${into.plannedRounds} ${into.plannedRounds == 1 ? 'round' : 'rounds'}',
      if (range.isNotEmpty)
        range
      else if (picked.any((s) => ratingRangeText(s).isNotEmpty))
        'any rating',
      if (out > 0) '$out to check',
    ].join(' · ');
  }

  /// What Combine will do, in the words of the sections chosen.
  String preview(Event e, List<Section> picked, Section into) {
    final sources = picked.where((s) => s.id != into.id).toList();
    final n = sources.fold(0, (sum, s) => sum + s.players.length);
    final from = nameList([for (final s in sources) s.name]);
    final round = played(into) + 1;
    final out = outOfRange(e, picked, into);
    final prizes = sources.where((s) => s.prizes.list.isNotEmpty);
    final cents = prizes
        .expand((s) => s.prizes.list)
        .fold(0, (sum, p) => sum + p.cents);
    return [
      '${n == 1 ? 'The 1 player' : 'The $n players'} of $from '
          '${n == 1 ? 'joins' : 'join'} ${into.name}'
          '${round > 1 ? ' from round $round, with the points they have' : ''}.',
      if (picked.any((s) => unplayedRounds(s) > 0))
        'Round $round is paired again with everyone.',
      if (out > 0)
        '$out ${out == 1 ? 'is' : 'are'} rated outside what ${into.name} '
            'takes.',
      if (prizes.isNotEmpty)
        "${nameList([for (final s in prizes) s.name])}'s prizes"
            '${cents == 0 ? '' : ' (${dollars(cents)})'} are not carried over.',
    ].join(' ');
  }

  /// Results typed or undone beside the open panel change what it can do.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => _panel(context),
  );

  Widget _panel(BuildContext context) {
    final e = widget.controller.event!, colors = Theme.of(context).colorScheme;
    final caption = TextStyle(fontSize: 12, color: colors.onSurfaceVariant);
    final all = offered(e), sections = picked(e), into = target(e, sections);
    // Worked out before it is asked for: what Combine would refuse is said
    // here, and the button waits.
    final problem = into == null
        ? null
        : widget.controller.combineProblem([
            for (final s in sections)
              if (s.id != into.id) s.id,
          ], into.id);
    final wrong = error ?? problem;
    final total = sections.fold(0, (sum, s) => sum + s.players.length);
    String size(Section s) => [
      '${s.players.length} ${s.players.length == 1 ? 'player' : 'players'}',
      if (played(s) > 0)
        '${played(s)} ${played(s) == 1 ? 'round' : 'rounds'} played'
      else if (s.rounds.isNotEmpty)
        'round 1 paired, not played',
    ].join(' · ');
    const lineHeight = 1.35, lines = 4;
    return SidePanel(
      title: 'Combine sections',
      onClose: widget.onClose,
      footer: [
        ConstrainedBox(
          key: const ValueKey('combine-preview'),
          // Room for the longest it usually says, so ticking a section moves
          // nothing. A line is drawn in whole pixels.
          constraints: BoxConstraints(
            minHeight:
                (MediaQuery.textScalerOf(context).scale(13) * lineHeight)
                    .ceilToDouble() *
                lines,
          ),
          child: Semantics(
            liveRegion: wrong != null,
            child: Text(
              wrong ??
                  (into != null
                      ? preview(e, sections, into)
                      : all.length < 2
                      ? 'There is no other section to combine with.'
                      : sections.isEmpty
                      ? 'Tick the sections that become one.'
                      : 'Tick the section to combine with '
                            '${sections.single.name}.'),
              style: TextStyle(
                fontSize: 13,
                height: lineHeight,
                color: wrong != null ? colors.error : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('combine-confirm'),
            onPressed: into == null || problem != null || busy ? null : combine,
            child: Text(
              into == null
                  ? 'Combine'
                  : 'Combine into ${into.name} · $total players',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      children: [
        // Two sections are the two to combine; more are ticked.
        if (all.length > 2) ...[
          Text('Sections to combine', style: caption),
          for (final s in all)
            PlainCheckRow(
              key: ValueKey('combine-pick-${s.id}'),
              value: chosen.contains(s.id),
              title: Text(s.name),
              subtitle: Text(size(s)),
              onChanged: busy ? null : (on) => toggle(s, on),
            ),
          const SizedBox(height: 8),
        ],
        if (into != null) ...[
          Text('Which way', style: caption),
          RadioGroup<String>(
            groupValue: into.id,
            onChanged: (v) => setState(() {
              keep = v;
              error = null;
            }),
            child: Column(
              children: [
                for (final s in sections)
                  RadioListTile<String>(
                    key: ValueKey('combine-into-${s.id}'),
                    value: s.id,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(
                      '${nameList([for (final o in sections)
                        if (o.id != s.id) o.name])} into ${s.name}',
                    ),
                    subtitle: Text(
                      all.length > 2
                          ? settings(e, sections, s)
                          // No list above gives the sizes, so say them here.
                          : '${s.name} has ${size(s)} · '
                                '${settings(e, sections, s)}',
                    ),
                  ),
              ],
            ),
          ),
          // It goes on record only once games have been played.
          if (sections.any((s) => played(s) > 0)) ...[
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('combine-reason'),
              controller: reason,
              decoration: const InputDecoration(labelText: 'Reason (optional)'),
              onEditingComplete: keepCursor,
              onSubmitted: problem == null ? (_) => combine() : null,
            ),
          ],
        ],
      ],
    );
  }
}

/// A preview stays on its original revision until explicitly refreshed.
class PrintPanel extends StatefulWidget {
  const PrintPanel({
    required this.event,
    required this.kind,
    required this.onClose,
    this.controller,
    this.sectionId,
    this.roundNumber,
    this.roundNumbers,
    this.ceiling = 0,
    this.forPrizes = false,
    this.generate,
    this.printing,
    this.printNow = false,
    this.chooseFolder,
    this.saveFile = saveArtifact,
    super.key,
  });
  final Event event;
  final TournamentController? controller;

  /// Asks for the folder SwissSys files go in, offered the last one used;
  /// null is Cancel. The computer's folder window unless a test passes its
  /// own.
  final Future<String?> Function(String? lastUsed)? chooseFolder;

  /// Asks where to keep a file and writes it there; null when the director
  /// cancelled. Tests pass their own.
  final Future<String?> Function(String name, List<int> bytes) saveFile;

  /// The printing service; tests pass their own.
  final RememberedPrinting? printing;

  /// Starts printing as soon as the panel opens, as when a direct print
  /// needs a printer chosen first.
  final bool printNow;
  final ReportKind kind;
  final String? sectionId;
  final int? roundNumber;
  final Map<String, int>? roundNumbers;
  final int ceiling;
  final bool forPrizes;
  final VoidCallback onClose;
  final Future<Uint8List> Function(Event event)? generate;
  @override
  State<PrintPanel> createState() => _PrintPanelState();
}

/// Binds generated bytes and stale-report approval to one event snapshot.
class _PrintPreviewJob {
  const _PrintPreviewJob(
    this.event,
    this.pdf, {
    required this.a4,
    this.approvedAtRevision,
  });
  final Event event;
  final Future<Uint8List> pdf;

  /// The paper [pdf] is laid out for.
  final bool a4;
  final int? approvedAtRevision;

  bool isStale(int? currentRevision) =>
      currentRevision != null && currentRevision != event.revision;

  bool canPrint(int? currentRevision) =>
      !isStale(currentRevision) || approvedAtRevision == currentRevision;

  _PrintPreviewJob approve(int? currentRevision) =>
      _PrintPreviewJob(event, pdf, a4: a4, approvedAtRevision: currentRevision);
}

class _PrintPanelState extends State<PrintPanel> {
  late _PrintPreviewJob preview = createPreview(widget.event);

  /// Rule 28J TD TIP: a by-name list after each round's board table.
  bool alphabetical = false;

  RememberedPrinting get service =>
      widget.printing ?? RememberedPrinting.shared;
  Event get snapshot => preview.event;
  bool printing = false;
  String? savedPath;

  /// Set when the last print went out on other paper than the preview.
  String? paperNote;
  int? get currentRevision => widget.controller?.event?.revision;

  /// The event as it is now, for a sheet of [kind]. Standings and prizes
  /// count a quad's rounds decided by withdrawals, which are never posted.
  Event current(ReportKind kind) {
    final c = widget.controller;
    if (c?.event == null) return snapshot;
    return switch (kind) {
      ReportKind.standings ||
      ReportKind.crosstable ||
      ReportKind.wallChart ||
      ReportKind.prizes => c!.pairingEvent,
      _ => c!.event!,
    };
  }

  bool get stale => preview.isStale(currentRevision);

  // A preview replaced before it was shown is never listened to; its error
  // (such as nothing to print) is shown by the preview that is, not raised
  // as an unhandled one. Found by the UI fuzzer.
  _PrintPreviewJob createPreview(Event event) {
    final a4 = service.a4, pdf = generate(event, a4: a4);
    pdf.then<void>(
      (_) {},
      onError: (_) {
        if (mounted) {
          setState(() {
            failed = pdf;
          });
        }
      },
    );
    return _PrintPreviewJob(event, pdf, a4: a4);
  }

  /// The last preview that could not be made: there is nothing to print.
  Future<Uint8List>? failed;

  /// Printers to choose from, shown in the panel while a print waits for
  /// one; [choosing] completes with the TD's choice, or null for Cancel.
  List<Printer>? printers;
  Printer? printer;
  Completer<Printer?>? choosing;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(changed);
    if (widget.printNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) printPreview();
      });
    }
  }

  Future<void> changePaper(bool value) async {
    final saved = service.setPaper(value);
    refresh();
    try {
      await saved;
    } catch (error, stack) {
      Diagnostics.record(
        'save paper size',
        'failed',
        error: error,
        stack: stack,
      );
      if (mounted) {
        showFailure(
          context,
          const TournamentException(
            'The paper size could not be saved. Choose it again next time.',
          ),
        );
      }
    }
  }

  /// Printers come from the computer; one added while the panel waits shows
  /// up here without starting the print over.
  Future<void> refreshPrinters() async {
    try {
      final found = await service.available();
      if (!mounted || choosing == null) return;
      if (found.isEmpty) {
        throw const TournamentException(
          'No printers are available. Add one in this computer\'s printer '
          'settings, or use Save PDF.',
        );
      }
      setState(() {
        printers = found;
        printer =
            found.where((p) => p.url == printer?.url).firstOrNull ??
            found.where((p) => p.isDefault).firstOrNull ??
            found.first;
      });
    } catch (e) {
      if (mounted) showFailure(context, e);
    }
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller?.removeListener(changed);
    choosing?.complete(null);
    choosing = null;
    super.dispose();
  }

  Future<Printer?> choosePrinter(List<Printer> available) {
    if (!mounted) return Future.value(null);
    choosing?.complete(null);
    final choice = choosing = Completer<Printer?>();
    setState(() {
      printers = available;
      printer =
          available.where((p) => p.url == printer?.url).firstOrNull ??
          available.where((p) => p.isDefault).firstOrNull ??
          available.first;
    });
    return choice.future;
  }

  void finishChoice(Printer? chosen) {
    final choice = choosing;
    choosing = null;
    setState(() => printers = null);
    choice?.complete(chosen);
  }

  Future<Uint8List> generate(Event event, {required bool a4}) async {
    if (widget.generate != null) return widget.generate!(event);
    final font = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-SemiBold.ttf'),
    );
    return reportPdf(
      event,
      widget.kind,
      sectionId: widget.sectionId,
      roundNumber: widget.roundNumber,
      roundNumbers: widget.roundNumbers,
      ceiling: widget.ceiling,
      forPrizes: widget.forPrizes,
      alphabetical: alphabetical,
      a4: a4,
      font: font,
      bold: bold,
    );
  }

  Future<void> printPreview({bool changePrinter = false}) async {
    if (printing) return;
    final job = preview;
    bool canSend() =>
        mounted && identical(preview, job) && job.canPrint(currentRevision);
    if (!canSend()) return;
    setState(() => printing = true);
    try {
      final bytes = await job.pdf;
      if (!mounted || !canSend()) return;
      await sendToPrinter(
        context,
        bytes,
        job.event.name,
        changePrinter: changePrinter,
        canSend: canSend,
        choose: choosePrinter,
        printing: widget.printing,
        builtA4: job.a4,
        relayout: (a4) => generate(job.event, a4: a4),
      );
      notePaper(job);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  void notePaper(_PrintPreviewJob job) {
    final printed = service.printedA4;
    if (!mounted) return;
    setState(() {
      paperNote = printed == null || printed == job.a4
          ? null
          : 'Printed on ${printed ? 'A4' : 'Letter'} to match the printer.';
    });
  }

  /// The computer's own print window, for copies, two-sided printing and
  /// trays. Opened only by asking for it.
  Future<void> printWithDialog() async {
    if (printing) return;
    final job = preview;
    bool canSend() =>
        mounted && identical(preview, job) && job.canPrint(currentRevision);
    if (!canSend()) return;
    setState(() => printing = true);
    try {
      final bytes = await job.pdf;
      if (!mounted || !canSend()) return;
      await service.printWithDialog(
        bytes,
        job.event.name,
        canSend: canSend,
        builtA4: job.a4,
        relayout: (a4) => generate(job.event, a4: a4),
      );
      notePaper(job);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => printing = false);
    }
  }

  /// Saves into the event's own folder, or asks where when it has none.
  Future<String?> save(String name, List<int> bytes) => saveForEvent(
    widget.controller?.repository,
    name,
    bytes,
    ask: widget.saveFile,
  );

  /// The previewed PDF as a file, to print from another computer or to send.
  Future<void> savePdf() async {
    final job = preview;
    try {
      final what = switch (widget.kind) {
        ReportKind.sections => 'player-list',
        ReportKind.packet || ReportKind.pairings => 'pairing-sheets',
        ReportKind.slips => 'result-slips',
        ReportKind.standings => 'standings',
        ReportKind.crosstable => 'crosstable',
        ReportKind.wallChart => 'wall-chart',
        ReportKind.prizes => 'prizes',
        ReportKind.conditions => 'event-conditions',
      };
      final path = await save(
        '$what-r${job.event.revision}.pdf',
        await job.pdf,
      );
      if (path != null && mounted) setState(() => savedPath = path);
    } catch (e) {
      if (mounted) showFailure(context, e);
    }
  }

  void refresh() => setState(() {
    preview = createPreview(current(widget.kind));
  });

  /// Standings as a spreadsheet or the plain-text crosstable, from the same
  /// revision as the preview.
  Future<void> saveFile({required bool csv}) async {
    final e = snapshot;
    try {
      final path = csv
          ? await save(
              'standings-r${e.revision}.csv',
              utf8.encode(standingsCsv(e, sectionId: widget.sectionId)),
            )
          : widget.kind == ReportKind.prizes
          ? await save(
              'prizes-r${e.revision}.txt',
              utf8.encode(prizeReport(e, sectionId: widget.sectionId)),
            )
          : widget.kind == ReportKind.wallChart
          ? await save(
              'wall-chart-r${e.revision}.txt',
              wallChart(
                e,
                asciiOnly: true,
                sectionId: widget.sectionId,
              ).codeUnits,
            )
          : await save(
              'crosstable-r${e.revision}.txt',
              crosstable(
                e,
                asciiOnly: true,
                sectionId: widget.sectionId,
              ).codeUnits,
            );
      if (path != null && mounted) setState(() => savedPath = path);
    } catch (error) {
      if (mounted) showFailure(context, error);
    }
  }

  /// The sections these sheets cover.
  Iterable<Section> get scopedSections => snapshot.sections.where(
    (s) =>
        (widget.sectionId == null || s.id == widget.sectionId) &&
        (widget.roundNumbers == null || widget.roundNumbers!.containsKey(s.id)),
  );

  /// The same rounds as SwissSys section files, for a screen that shows
  /// pairings from them. They go straight into the chosen folder under the
  /// names SwissSys gives them, replacing an earlier save of the round.
  Future<void> saveSwissSys() async {
    final e = snapshot;
    try {
      final files = swissSysFiles(
        e,
        sections: scopedSections.map((s) => s.id),
        rounds: {
          for (final s in scopedSections)
            s.id: ?(widget.roundNumbers?[s.id] ?? widget.roundNumber),
        },
      );
      final String path;
      if (kIsWeb) {
        path = files.length == 1
            ? files.keys.single
            : 'swisssys-r${e.revision}.zip';
        downloadFile(
          path,
          files.length == 1 ? files.values.single : swissSysZip(files),
        );
      } else {
        final preferences = widget.controller?.repository;
        final own = eventFolder(preferences);
        final lastUsed = preferences?.readPreference('swissSysFolder');
        final folder =
            own ??
            (widget.chooseFolder != null
                ? await widget.chooseFolder!(lastUsed)
                : await getDirectoryPath(
                    initialDirectory: lastUsed,
                    confirmButtonText: 'Save here',
                  ));
        if (folder == null) return;
        final written = writeSwissSysFiles(files, folder);
        if (own == null) {
          preferences?.writePreference('swissSysFolder', folder);
        } else if (preferences != null) {
          // The event's own files from now on, kept current with the rest.
          SwissSysFolderFiles.remember(preferences, own, files.keys);
        }
        path = written.length == 1 ? written.single : folder;
      }
      if (mounted) setState(() => savedPath = path);
    } catch (error) {
      if (mounted) showFailure(context, error);
    }
  }

  /// The sheets' rounds as PGN headers without moves, for whoever enters
  /// the games afterwards.
  Future<void> savePgn() async {
    final e = snapshot;
    try {
      final sections = [
        for (final s in e.sections)
          if ((widget.sectionId == null || s.id == widget.sectionId) &&
              (widget.roundNumbers == null ||
                  widget.roundNumbers!.containsKey(s.id)))
            s,
      ];
      final pgn = pgnHeaders(
        e,
        sections: sections.map((s) => s.id),
        rounds: {
          for (final s in sections)
            s.id:
                ?(widget.roundNumbers?[s.id] ??
                widget.roundNumber ??
                // A fixed schedule prints whole; its file is whole too.
                (hasFixedSchedule(s) ? null : s.rounds.lastOrNull?.number)),
        },
      );
      final path = await save('games-r${e.revision}.pgn', utf8.encode(pgn));
      if (path != null && mounted) setState(() => savedPath = path);
    } catch (error) {
      if (mounted) showFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final section = snapshot.sections
        .where((s) => s.id == widget.sectionId)
        .firstOrNull;
    final what = switch (widget.kind) {
      ReportKind.sections => 'Player list',
      ReportKind.packet || ReportKind.pairings => 'Pairing sheets',
      ReportKind.slips => 'Result slips',
      ReportKind.standings => 'Standings',
      ReportKind.crosstable => 'Crosstable',
      ReportKind.wallChart => 'Wall chart',
      ReportKind.prizes => 'Prizes',
      ReportKind.conditions => 'Event conditions',
    };
    final ranking =
        widget.kind == ReportKind.standings ||
        widget.kind == ReportKind.crosstable ||
        widget.kind == ReportKind.wallChart ||
        widget.kind == ReportKind.prizes;
    final pairingSheet =
        widget.kind == ReportKind.packet || widget.kind == ReportKind.pairings;
    final slips = widget.kind == ReportKind.slips;
    String scopeLabel(Section s) {
      if (widget.kind == ReportKind.conditions) return 'Whole event';
      if (widget.kind == ReportKind.sections) {
        return '${s.players.length} ${s.players.length == 1 ? 'player' : 'players'}';
      }
      if ((pairingSheet || slips) && hasFixedSchedule(s) && !s.sideGames) {
        return 'All rounds';
      }
      var number =
          widget.roundNumbers?[s.id] ??
          widget.roundNumber ??
          s.rounds.lastOrNull?.number ??
          0;
      if (ranking && hasFixedQuadSchedule(s)) {
        // A quad's coming rounds are listed before anyone plays them.
        final begun = s.rounds.where((r) => r.complete || r.hasPlay);
        number = math.min(number, begun.lastOrNull?.number ?? 0);
      }
      return number == 0 ? 'Before round 1' : 'Round $number';
    }

    // Which sections are at which round: one line per round when they differ.
    final byRound = <String, List<String>>{};
    for (final s in scopedSections) {
      byRound.putIfAbsent(scopeLabel(s), () => []).add(s.name);
    }
    // A round printed for every section leaves out those that have not got
    // to it; the director is told which.
    final leftOut = [
      if (widget.sectionId == null && widget.roundNumbers != null)
        for (final s in snapshot.sections)
          if (s.players.isNotEmpty && !widget.roundNumbers!.containsKey(s.id))
            s.name,
    ];
    final current = preview.canPrint(currentRevision);
    final canPrint = current && !identical(preview.pdf, failed);
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    return SidePanel(
      key: const ValueKey('print-panel'),
      title: '$what · ${section?.name ?? 'all sections'}',
      width: 480,
      scrolls: false,
      onClose: widget.onClose,
      children: [
        LayoutBuilder(
          builder: (context, layout) {
            // In a low window with large text the whole panel scrolls,
            // rather than squeeze its parts into each other.
            final height = math.max(
              layout.maxHeight,
              MediaQuery.textScalerOf(context).scale(320),
            );
            return SingleChildScrollView(
              child: SizedBox(
                height: height,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // What goes on the paper. Only this part scrolls, when text is
                    // large or many sections differ, so Print is never cut off.
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: height * 0.4),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (ranking) ...[
                              _kinds(
                                const ValueKey('print-ranking-kind'),
                                const [
                                  (ReportKind.standings, 'Standings'),
                                  (ReportKind.crosstable, 'Crosstable'),
                                  (ReportKind.wallChart, 'Wall chart'),
                                  (ReportKind.prizes, 'Prizes'),
                                ],
                              ),
                              const SizedBox(height: 8),
                            ] else if (pairingSheet || slips) ...[
                              _kinds(const ValueKey('print-pairing-kind'), [
                                (
                                  slips ? ReportKind.packet : widget.kind,
                                  'Pairing sheets',
                                ),
                                (ReportKind.slips, 'Result slips'),
                              ]),
                              const SizedBox(height: 8),
                            ],
                            // Side by side while they fit, one above the other
                            // when large text or many sections need the width.
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 12,
                              children: [
                                Text(
                                  byRound.length == 1
                                      ? byRound.keys.single
                                      : [
                                          for (final MapEntry(:key, :value)
                                              in byRound.entries)
                                            '$key: ${value.join(', ')}',
                                        ].join('\n'),
                                  key: const ValueKey('print-scope'),
                                  style: muted,
                                ),
                                Text(
                                  service.a4 ? 'A4 paper' : 'Letter paper',
                                  key: const ValueKey('print-paper-size'),
                                  style: muted,
                                ),
                              ],
                            ),
                            if (slips)
                              Text(
                                'One slip for each board without a result, '
                                'ten to a page. Players mark it, sign and '
                                'hand it in.',
                                key: const ValueKey('print-slips-note'),
                                style: muted,
                              ),
                            if (leftOut.isNotEmpty)
                              Text(
                                'Not on these sheets, with no round '
                                '${widget.roundNumber}: ${leftOut.join(', ')}',
                                key: const ValueKey('print-left-out'),
                                style: muted,
                              ),
                            if (widget.ceiling > 0)
                              Text(
                                'Prize class: Under ${widget.ceiling}',
                                style: muted,
                              ),
                            if (widget.forPrizes)
                              Text(
                                'Excluding early round-robin withdrawals',
                                style: muted,
                              ),
                            if (pairingSheet)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: PlainCheckRow(
                                  key: const ValueKey('print-alphabetical'),
                                  title: Text(
                                    scopedSections.length > 1
                                        ? 'Also list every player by name'
                                        : 'Also list each round by name',
                                  ),
                                  value: alphabetical,
                                  onChanged: printing
                                      ? null
                                      : (v) {
                                          alphabetical = v;
                                          refresh();
                                        },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: _PrintActions(
                        onClose: widget.onClose,
                        items: (first) => _moreItems(
                          first,
                          canPrint: canPrint,
                          ranking: ranking,
                          pairingSheet: pairingSheet,
                        ),
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('print-preview'),
                            onPressed: canPrint && !printing
                                ? printPreview
                                : null,
                            // The label stays while printing and an hourglass takes
                            // the icon's place, so the buttons beside it do not
                            // move.
                            icon: printing
                                ? const Icon(
                                    Icons.hourglass_top,
                                    semanticLabel: 'Printing',
                                  )
                                : const Icon(Icons.print_outlined),
                            label: const Text('Print'),
                          ),
                          OutlinedButton(
                            key: const ValueKey('save-pdf'),
                            onPressed: canPrint ? savePdf : null,
                            child: const Text('Save PDF'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Stack(
                        key: const ValueKey('print-sheet'),
                        children: [
                          Positioned.fill(child: _preview(context)),
                          // A question or a warning lies over the top of the
                          // preview, under the buttons it is about, so neither
                          // they nor the page move.
                          if (stale || printers != null)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: height * 0.4,
                                ),
                                child: Container(
                                  key: const ValueKey('print-notice'),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceContainerHigh,
                                    border: Border.symmetric(
                                      horizontal: BorderSide(
                                        color: colors.outlineVariant,
                                      ),
                                    ),
                                  ),
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      16,
                                      12,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        if (stale) _staleNotice(current),
                                        if (stale && printers != null)
                                          const SizedBox(height: 16),
                                        if (printers case final available?)
                                          _printerChoice(available),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Under the preview, which gives up the room: the page above
                    // it stays where it is.
                    if (savedPath != null || paperNote != null)
                      Container(
                        constraints: BoxConstraints(maxHeight: height * 0.25),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: colors.outlineVariant),
                          ),
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (savedPath != null)
                                  SelectableText(
                                    'Saved to $savedPath',
                                    key: const ValueKey('print-saved'),
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                if (paperNote case final note?)
                                  Text(
                                    note,
                                    key: const ValueKey('print-paper-note'),
                                    style: const TextStyle(fontSize: 13),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  /// Which sheet of the same standings: each a whole word on its own chip,
  /// close enough to share one line at the usual text size and wrapping
  /// whole at a larger one.
  Widget _kinds(Key key, List<(ReportKind, String)> choices) => Wrap(
    key: key,
    spacing: 4,
    runSpacing: 4,
    children: [
      for (final (kind, label) in choices)
        ChoiceChip(
          key: ValueKey('print-kind-${kind.name}'),
          chipAnimationStyle: noChipAnimation,
          label: Text(
            label,
            softWrap: false,
            style: const TextStyle(fontSize: 13),
          ),
          labelPadding: EdgeInsets.zero,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          selected: widget.kind == kind,
          onSelected: (_) {
            if (kind == widget.kind) return;
            showPrint(
              context,
              current(kind),
              sectionId: widget.sectionId,
              // The rankings say which round they are after themselves.
              roundNumber:
                  kind == ReportKind.slips || widget.kind == ReportKind.slips
                  ? widget.roundNumber
                  : null,
              ceiling: widget.ceiling,
              forPrizes: widget.forPrizes,
              kind: kind,
              printing: widget.printing,
            );
          },
        ),
    ],
  );

  /// Everything done now and then rather than at every print, in one list.
  /// The first choice that can be made now takes [first], where the keyboard
  /// starts.
  List<Widget> _moreItems(
    FocusNode first, {
    required bool canPrint,
    required bool ranking,
    required bool pairingSheet,
  }) {
    var given = false;
    FocusNode? start(bool enabled) {
      if (given || !enabled) return null;
      given = true;
      return first;
    }

    Widget paper(bool a4, String label) => MergeSemantics(
      child: Semantics(
        checked: service.a4 == a4,
        inMutuallyExclusiveGroup: true,
        child: MenuItemButton(
          key: ValueKey(a4 ? 'print-paper-a4' : 'print-paper-letter'),
          focusNode: start(!printing),
          leadingIcon: SizedBox(
            width: 18,
            child: service.a4 == a4 ? const Icon(Icons.check, size: 18) : null,
          ),
          onPressed: printing
              ? null
              : () {
                  if (service.a4 != a4) changePaper(a4);
                },
          child: Text(label),
        ),
      ),
    );
    // Lined up with the paper sizes, whose check needs the room.
    Widget item(String key, String label, VoidCallback? onPressed) =>
        MenuItemButton(
          key: ValueKey(key),
          focusNode: start(onPressed != null),
          leadingIcon: const SizedBox(width: 18),
          onPressed: onPressed,
          child: Text(label),
        );
    // Made in the order listed, so the first to be ready takes [first].
    final everyPrint = [
      item(
        'print-choose-printer',
        'Choose printer…',
        canPrint && !printing ? () => printPreview(changePrinter: true) : null,
      ),
      // A browser's Print already opens its own window.
      if (!kIsWeb)
        item(
          'print-system-dialog',
          'Copies and options…',
          canPrint && !printing ? printWithDialog : null,
        ),
      const Divider(),
      paper(false, 'Letter paper'),
      paper(true, 'A4 paper'),
    ];
    final files = [
      if (ranking && widget.kind != ReportKind.prizes)
        item('save-standings-csv', 'Save CSV', () => saveFile(csv: true)),
      if (ranking)
        item(
          'save-crosstable-text',
          widget.kind == ReportKind.prizes
              ? 'Save text prize report'
              : 'Save text crosstable',
          () => saveFile(csv: false),
        ),
      if (pairingSheet && scopedSections.any(swissSysExportable))
        item(
          'save-swisssys',
          'Save SwissSys files',
          canPrint ? saveSwissSys : null,
        ),
      if (pairingSheet &&
          scopedSections.any((s) => pgnExportable(s) && s.rounds.isNotEmpty))
        item('save-pgn', 'Save PGN headers', canPrint ? savePgn : null),
    ];
    return [...everyPrint, if (files.isNotEmpty) const Divider(), ...files];
  }

  Widget _staleNotice(bool canPrint) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Out of date — the event has changed.',
        key: ValueKey('print-stale'),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: refresh,
            child: const Text('Refresh preview'),
          ),
          if (!canPrint)
            TextButton(
              onPressed: () =>
                  setState(() => preview = preview.approve(currentRevision)),
              child: const Text('Print older version'),
            ),
        ],
      ),
    ],
  );

  /// The first print, or Choose printer…, asks here; the Print above waits.
  Widget _printerChoice(List<Printer> available) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PlainSelect<Printer?>(
        key: const ValueKey('print-printer'),
        label: 'Printer',
        value: printer,
        options: [for (final p in available) SelectOption(p, p.name)],
        onChanged: (p) => setState(() => printer = p),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('print-to-printer'),
            onPressed: printer == null ? null : () => finishChoice(printer),
            icon: const Icon(Icons.print_outlined),
            label: const Text('Print'),
          ),
          TextButton(
            key: const ValueKey('print-cancel-printer'),
            onPressed: () => finishChoice(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('print-refresh-printers'),
            onPressed: refreshPrinters,
            child: const Text('Refresh list'),
          ),
        ],
      ),
    ],
  );

  Widget _preview(BuildContext context) => FutureBuilder<Uint8List>(
    future: preview.pdf,
    builder: (context, result) {
      if (result.connectionState != ConnectionState.done) {
        return const Center(child: Text('Preparing…'));
      }
      if (result.hasError) {
        // Nothing went wrong: there is nothing to print, and it says why.
        if (result.error case TournamentException(:final message)) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Text(message),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Text('Could not make the PDF. ${plainMessage(result.error!)}'),
              TextButton(
                onPressed: () => setState(() {
                  preview = createPreview(snapshot);
                }),
                child: const Text('Retry'),
              ),
            ],
          ),
        );
      }
      if (!result.hasData) {
        return const Center(child: Text('Preparing…'));
      }
      return PdfPreview(
        build: (_) => result.data!,
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowSharing: false,
        allowPrinting: false,
        useActions: false,
        scrollViewDecoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
        ),
        pdfFileName: 'meow-r${snapshot.revision}.pdf',
      );
    },
  );
}

/// The Print panel's buttons, ending in More: the list of what is done now
/// and then. The list opens at once under the whole row, as wide as it, so
/// it stays inside the panel; the keyboard starts on its first choice, and
/// Esc closes the list and not the panel behind it.
class _PrintActions extends StatefulWidget {
  const _PrintActions({
    required this.children,
    required this.items,
    required this.onClose,
  });

  /// Closes the panel.
  final VoidCallback onClose;
  final List<Widget> children;

  /// The list's choices, given the focus node its first one takes.
  final List<Widget> Function(FocusNode first) items;
  @override
  State<_PrintActions> createState() => _PrintActionsState();
}

class _PrintActionsState extends State<_PrintActions> {
  final menu = MenuController();
  final button = FocusNode(debugLabel: 'print more'),
      first = FocusNode(debugLabel: 'print more, first choice');

  @override
  void dispose() {
    button.dispose();
    first.dispose();
    super.dispose();
  }

  void toggle() {
    if (menu.isOpen) return menu.close();
    button.requestFocus();
    menu.open();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && menu.isOpen && first.context != null) first.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => MenuAnchor(
      controller: menu,
      childFocusNode: button,
      consumeOutsideTap: true,
      crossAxisUnconstrained: false,
      style: MenuStyle(
        minimumSize: WidgetStatePropertyAll(Size(box.maxWidth, 0)),
      ),
      menuChildren: widget.items(first),
      // A menu's own Esc goes to the page's text selection when the list is
      // closed, and stops there; so these buttons answer it themselves.
      builder: (context, _, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              menu.isOpen ? menu.close() : widget.onClose(),
        },
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ...widget.children,
              OutlinedButton.icon(
                key: const ValueKey('print-more'),
                focusNode: button,
                icon: const Icon(Icons.expand_more, size: 18),
                iconAlignment: IconAlignment.end,
                label: const Text('More'),
                onPressed: toggle,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void showPrint(
  BuildContext context,
  Event event, {
  String? sectionId,
  int? roundNumber,
  int ceiling = 0,
  bool forPrizes = false,
  ReportKind kind = ReportKind.packet,
  bool printNow = false,
  DockController? dock,
  RememberedPrinting? printing,
}) {
  dock ??= Dock.maybeOf(context);
  if (dock == null) return;
  // Freeze the round too: refreshing must not silently switch to a new round.
  final scoped = event.sections.where(
    (s) =>
        (sectionId == null || s.id == sectionId) &&
        // A quad's sheet is its whole schedule, posted or not.
        (roundNumber == null ||
            hasFixedQuadSchedule(s) ||
            s.rounds.any((r) => r.number == roundNumber)),
  );
  final numbers = scoped
      .map((s) => s.rounds.lastOrNull?.number)
      .whereType<int>()
      .toSet();
  final number = roundNumber ?? (numbers.length == 1 ? numbers.single : null);
  // The prize standings are a different report from the full standings,
  // so switching between them opens a fresh panel.
  final id = ('print', kind, sectionId, number, forPrizes, event.revision);
  dock.show(
    id,
    PrintPanel(
      key: ValueKey(id),
      event: event,
      controller: dock.tournament,
      kind: kind,
      sectionId: sectionId,
      roundNumber: number,
      roundNumbers: {
        for (final s in scoped)
          s.id: s.rounds.any((r) => r.number == roundNumber)
              ? roundNumber!
              : s.rounds.lastOrNull?.number ?? 0,
      },
      ceiling: ceiling,
      forPrizes: forPrizes,
      printNow: printNow,
      printing: printing,
      onClose: dock.close,
    ),
  );
}

/// Where a player is: a large, read-only answer to "where am I playing?",
/// readable by the player standing across the table.
class LookupPanel extends StatefulWidget {
  const LookupPanel({
    required this.controller,
    required this.onClose,
    super.key,
  });
  final TournamentController controller;
  final VoidCallback onClose;
  @override
  State<LookupPanel> createState() => _LookupPanelState();
}

class _LookupPanelState extends State<LookupPanel> {
  final query = TextEditingController();
  final queryFocus = FocusNode(debugLabel: 'player-lookup');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) queryFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    query.dispose();
    queryFocus.dispose();
    super.dispose();
  }

  List<Player> matches(Event e) {
    final q = query.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final words = q.split(RegExp(r'\s+'));
    final number = q.startsWith('#') ? int.tryParse(q.substring(1)) : null;
    final numbered = {
      if (number != null)
        for (final s in e.sections)
          for (final MapEntry(:key, :value) in pairingNumbers(e, s).entries)
            if (value == number) key,
    };
    return e.players
        .where(
          (p) =>
              p.memberId == q ||
              numbered.contains(p.id) ||
              words.every((w) => p.name.toLowerCase().contains(w)),
        )
        .toList();
  }

  int? nextBye(Section s, Player p) {
    final rounds =
        p.byes.keys
            .where((n) => n > s.rounds.length && n <= s.plannedRounds)
            .toList()
          ..sort();
    return rounds.firstOrNull;
  }

  String score(Event e, Section s, Player p) => halves(
    standings(e, s).where((r) => r.player.id == p.id).firstOrNull?.points ?? 0,
  );

  /// This round for [p]: board and opponent, a bye, or why neither.
  (String, String?) answer(Event e, Player p) {
    final s = e.sectionOf(p.id);
    if (p.withdrawn) return ('Withdrawn', s?.name);
    if (s == null) return ('Not in a section yet', null);
    final r = currentRound(s, p.id);
    if (r == null) return ('Not paired yet', s.name);
    final bye = r.byes.where((b) => b.player == p.id).firstOrNull;
    final where = '${s.name} · round ${r.number}';
    if (bye != null) {
      return (
        'Bye this round · ${bye.points == 0 ? 'no points' : pointsText(bye.points)}',
        where,
      );
    }
    final seats = roundSeats(r, p.id);
    if (seats.isEmpty) return ('Not paired this round', where);
    // A double game is two seats at one board, the colors swapped.
    final colors = seats
        .map((x) => x.white ? 'White' : 'Black')
        .join(', then ');
    return (
      'Board ${seats.first.game.board} · $colors vs ${e.player(seats.first.opponent).name}',
      where,
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.controller.event!, colors = Theme.of(context).colorScheme;
    // Quads as Pairings shows them, whose schedule stands before its rounds
    // are posted.
    final shown = widget.controller.pairingEvent;
    final found = matches(e);
    return SidePanel(
      key: const ValueKey('lookup-panel'),
      title: 'Find player',
      width: 480,
      onClose: widget.onClose,
      children: [
        TextField(
          key: const ValueKey('lookup-query'),
          controller: query,
          focusNode: queryFocus,
          autofocus: true,
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(
            labelText: 'Name, US Chess ID or #number',
            prefixIcon: Icon(Icons.search),
          ),
          onEditingComplete: keepCursor,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        if (query.text.trim().isNotEmpty && found.isEmpty)
          Text(
            'No player matches “${query.text.trim()}”.',
            style: TextStyle(fontSize: 18, color: colors.onSurfaceVariant),
          ),
        if (found.isNotEmpty)
          Text(
            '${found.length} ${found.length == 1 ? 'match' : 'matches'}${found.length > 20 ? ' · showing the first 20; refine your search' : ''}',
          ),
        for (final p in found.take(20)) ...[
          Semantics(
            container: true,
            child: Padding(
              key: ValueKey('lookup-${p.id}'),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Builder(
                builder: (context) {
                  final (main, where) = answer(shown, p);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      Text(
                        'US Chess ID: ${p.memberId.isEmpty ? 'not recorded' : p.memberId}',
                      ),
                      if (e.sectionOf(p.id) case final section?) ...[
                        Text(
                          'Pairing #${pairingNumbers(e, section)[p.id]} · Score ${score(e, section, p)}',
                        ),
                        if (nextBye(section, p) case final round?)
                          Text(
                            'Round $round bye: ${p.byes[round] == 0 ? 'no points' : pointsText(p.byes[round]!)}',
                          ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        main,
                        style: const TextStyle(fontSize: 24, height: 1.25),
                      ),
                      if (where != null)
                        Text(
                          where,
                          style: TextStyle(
                            fontSize: 16,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          Divider(color: colors.outlineVariant),
        ],
      ],
    );
  }
}

/// First print chooses a device, through [choose]; subsequent prints use
/// it directly. True once the job has gone to a printer.
Future<bool> sendToPrinter(
  BuildContext context,
  Uint8List bytes,
  String name, {
  required Future<Printer?> Function(List<Printer>) choose,
  bool changePrinter = false,
  bool Function()? canSend,
  RememberedPrinting? printing,
  bool? builtA4,
  Future<Uint8List> Function(bool a4)? relayout,
}) async {
  Object? preferenceError;
  final success = await (printing ?? RememberedPrinting.shared).print(
    bytes,
    name,
    builtA4: builtA4,
    relayout: relayout,
    changePrinter: changePrinter,
    canSend: canSend,
    onPreferenceError: (error) => preferenceError = error,
    choose: choose,
  );
  if (context.mounted && success && preferenceError != null) {
    showFailure(
      context,
      const TournamentException(
        'Sent to printer, but the printer preference could not be saved. Choose the printer again next time.',
      ),
    );
  }
  return success;
}

/// Prints straight to the remembered printer, saying so in the workspace's
/// status line from the first press until the job has gone: a job can take
/// minutes, and a second press meanwhile is answered there, not printed.
Future<void> printSheets(
  BuildContext context,
  Event event, {
  String? sectionId,
  int? roundNumber,
  bool currentRoundOnly = false,
  int ceiling = 0,
  bool forPrizes = false,
  ReportKind kind = ReportKind.sections,
  DockController? dock,
  RememberedPrinting? printing,
}) async {
  final service = printing ?? RememberedPrinting.shared;
  final panels = dock ?? Dock.maybeOf(context);
  // The printer's name, once known, for "Sending to …" and "Sent to …".
  String? printer;
  String sending() =>
      printer == null ? 'Sending to the printer…' : 'Sending to $printer…';
  if (panels?.printStatus.value?.sending ?? false) {
    final now = panels!.printStatus.value!.message;
    panels.reportPrint(
      PrintStatus(
        now.startsWith('Already printing') ? now : 'Already printing · $now',
        sending: true,
      ),
    );
    return;
  }
  panels?.reportPrint(PrintStatus(sending(), sending: true));
  var sent = false;
  try {
    try {
      printer = (await service.preference.read())?.name;
    } catch (_) {
      // The print itself reports a preference it cannot read.
    }
    if (printer != null && (panels?.printStatus.value?.sending ?? false)) {
      panels?.reportPrint(PrintStatus(sending(), sending: true));
    }
    final font = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-SemiBold.ttf'),
    );
    Future<Uint8List> sheet(bool a4) => reportPdf(
      event,
      kind,
      sectionId: sectionId,
      roundNumber: roundNumber,
      currentRoundOnly: currentRoundOnly,
      ceiling: ceiling,
      forPrizes: forPrizes,
      a4: a4,
      font: font,
      bold: bold,
    );
    final a4 = service.a4;
    final bytes = await sheet(a4);
    if (!context.mounted) return;
    sent = await sendToPrinter(
      context,
      bytes,
      event.name,
      printing: printing,
      builtA4: a4,
      relayout: sheet,
      // No printer remembered yet: choose one in the print panel, which
      // prints as soon as it opens.
      choose: (_) async {
        // The panel takes over from the status line.
        panels?.reportPrint(null);
        if (context.mounted) {
          showPrint(
            context,
            event,
            sectionId: sectionId,
            roundNumber: roundNumber,
            ceiling: ceiling,
            forPrizes: forPrizes,
            kind: kind,
            printNow: true,
            dock: dock,
            printing: printing,
          );
        }
        return null;
      },
    );
  } catch (e) {
    if (context.mounted) showFailure(context, e);
  } finally {
    panels?.reportPrint(
      sent ? PrintStatus('Sent to ${printer ?? 'the printer'}') : null,
    );
  }
}
