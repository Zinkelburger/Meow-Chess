import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/event_template.dart';
import '../domain/model.dart';
import 'pane_controls.dart';
import 'select.dart';

/// The start screen's buttons and the form that takes their place, in room
/// kept for the taller of the two: opening the form moves nothing below it.
class StartActions extends StatelessWidget {
  const StartActions({required this.child, super.key});
  final Widget child;

  /// The form with its folder and set-up lines, at normal text size.
  static const height = 140.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight: MediaQuery.textScalerOf(context).scale(height),
    ),
    child: Align(alignment: Alignment.topLeft, heightFactor: 1, child: child),
  );
}

/// Names a new event, or a duplicate of one of [events]. It keeps what is
/// typed to itself, so a key press redraws the form and not the app.
class NewEventForm extends StatefulWidget {
  const NewEventForm({
    required this.opened,
    required this.source,
    required this.events,
    required this.read,
    required this.saveLabel,
    required this.onSave,
    required this.onCancel,
    this.folder,
    super.key,
  });

  /// Changes each time a button opens the form, which brings the cursor back
  /// to the name even when the form was open already.
  final int opened;

  /// The event to duplicate, or null for a new one.
  final String? source;

  /// What can be duplicated: path and name.
  final List<(String, String)> events;

  /// Reads an event to describe its set-up; null when it cannot be read.
  final Event? Function(String path) read;

  final String saveLabel;

  /// Makes the event, or says what is wrong with what was entered.
  final Future<String?> Function(String name, String? source) onSave;
  final VoidCallback onCancel;

  /// The line saying where an event called [name] will be saved, on a
  /// computer with folders.
  final Widget Function(String name)? folder;

  @override
  State<NewEventForm> createState() => _NewEventFormState();
}

class _NewEventFormState extends State<NewEventForm> {
  final name = TextEditingController();
  final focus = FocusNode();
  late String? source = widget.source;
  String? problem;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _focusName();
  }

  @override
  void didUpdateWidget(NewEventForm old) {
    super.didUpdateWidget(old);
    if (widget.opened == old.opened) return;
    source = widget.source;
    problem = null;
    _focusName();
  }

  /// Autofocus is not enough: the click that opened the form gave the focus
  /// to the page's text selection, and autofocus never takes it from anyone.
  void _focusName() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) focus.requestFocus();
  });

  @override
  void dispose() {
    name.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    saving = true;
    final wrong = name.text.trim().isEmpty
        ? 'Enter the event name.'
        : await widget.onSave(name.text.trim(), source);
    saving = false;
    if (!mounted) return;
    setState(() => problem = wrong);
    if (wrong != null) focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final note = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final copied = source == null ? null : widget.read(source!);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (source != null)
                SizedBox(
                  width: 320,
                  child: PlainSelect<String>(
                    key: const ValueKey('new-event-template'),
                    label: 'Event to duplicate',
                    value: source!,
                    options: [
                      for (final (path, name) in widget.events)
                        SelectOption(path, name),
                    ],
                    onChanged: (v) => setState(() {
                      source = v;
                      problem = null;
                    }),
                  ),
                ),
              SizedBox(
                width: 320,
                child: TextField(
                  key: const ValueKey('new-event-name'),
                  controller: name,
                  focusNode: focus,
                  decoration: const InputDecoration(labelText: 'Event name'),
                  onEditingComplete: keepCursor,
                  onSubmitted: (_) => save(),
                  // The folder line names the event.
                  onChanged: (_) => setState(() => problem = null),
                ),
              ),
              FilledButton(onPressed: save, child: Text(widget.saveLabel)),
              TextButton(
                onPressed: widget.onCancel,
                child: const Text('Cancel'),
              ),
            ],
          ),
          if (widget.folder case final folder?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: folder(name.text),
            ),
          // One line for both, so a mistake moves nothing either.
          if (problem != null || source != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: problem != null
                  ? Text(
                      problem!,
                      key: const ValueKey('new-event-problem'),
                      style: note.copyWith(color: colors.error),
                    )
                  : Text(
                      copied == null
                          ? 'That event could not be read.'
                          : templateNote(copied),
                      key: const ValueKey('new-event-template-note'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: note,
                    ),
            ),
        ],
      ),
    );
  }
}
