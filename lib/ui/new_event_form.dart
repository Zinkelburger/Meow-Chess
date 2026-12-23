import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/event_template.dart';
import '../domain/model.dart';
import 'pane_controls.dart';
import 'select.dart';

/// Names a new event, or a duplicate of one of [events]. It keeps what is
/// typed to itself, so a key press redraws the form and not the app.
class NewEventForm extends StatefulWidget {
  const NewEventForm({
    required this.opened,
    required this.source,
    required this.events,
    required this.read,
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
  /// The narrowest form, at normal text size, with its fields and buttons
  /// side by side.
  static const _oneRow = 400.0;

  final name = TextEditingController();
  final focus = FocusNode();

  /// The field keeps its cursor when a resized window moves it.
  final nameField = GlobalKey();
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
    final nameBox = KeyedSubtree(
      key: nameField,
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
    );
    final from = source == null
        ? null
        : PlainSelect<String>(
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
          );
    final buttons = [
      FilledButton(onPressed: save, child: const Text('Create event')),
      OutlinedButton(onPressed: widget.onCancel, child: const Text('Cancel')),
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >=
              MediaQuery.textScalerOf(context).scale(_oneRow);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wide)
                Row(
                  spacing: 12,
                  children: [
                    Expanded(child: nameBox),
                    if (from == null) ...buttons else Expanded(child: from),
                  ],
                )
              else ...[
                nameBox,
                if (from != null) ...[const SizedBox(height: 12), from],
              ],
              if (!wide || from != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(spacing: 12, runSpacing: 12, children: buttons),
                ),
              ?widget.folder?.call(name.text),
              // One line for both, so a mistake moves nothing either.
              if (problem != null)
                Text(
                  problem!,
                  key: const ValueKey('new-event-problem'),
                  style: note.copyWith(color: colors.error),
                )
              else if (source != null)
                Text(
                  copied == null
                      ? 'That event could not be read.'
                      : templateNote(copied),
                  key: const ValueKey('new-event-template-note'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: note,
                ),
            ],
          );
        },
      ),
    );
  }
}
