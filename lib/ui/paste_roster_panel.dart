import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/tournament_controller.dart';
import 'side_panel.dart';
import 'roster_import_panel.dart';

/// Pastes spreadsheet rows as players. The text is kept as a draft until
/// it imports.
class PasteRosterPanel extends StatefulWidget {
  const PasteRosterPanel({
    super.key,
    required this.controller,
    required this.onClose,
    required this.onImported,
  });
  final TournamentController controller;
  final VoidCallback onClose;
  final ValueChanged<String> onImported;
  @override
  State<PasteRosterPanel> createState() => PasteRosterPanelState();
}

class PasteRosterPanelState extends State<PasteRosterPanel> {
  late final text = TextEditingController(
    text: widget.controller.workspaceState.read('import-draft') ?? '',
  );

  /// Reviews the pasted rows in the import window; the draft stays until
  /// they are imported.
  Future<void> review() async {
    if (text.text.trim().isEmpty) return;
    final summary = await showRosterImport(
      context,
      controller: widget.controller,
      source: text.text,
      filename: 'Pasted rows',
    );
    if (summary == null || !mounted) return;
    widget.controller.workspaceState.write('import-draft', '');
    text.clear();
    widget.onImported(summary);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final draftError =
        widget.controller.workspaceState.failures['import-draft'];
    return SidePanel(
      title: 'Paste players',
      onClose: widget.onClose,
      // Always in sight, however long the pasted list is.
      footer: [
        Text(
          draftError != null
              ? 'Draft not saved to disk. $draftError'
              : text.text.isEmpty
              ? 'Nothing pasted yet'
              : 'Not imported yet · kept as a draft',
          style: TextStyle(
            fontSize: 13,
            color: draftError == null ? colors.onSurfaceVariant : colors.error,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: text.text.trim().isEmpty ? null : review,
              child: const Text('Review import'),
            ),
            if (draftError != null)
              TextButton(
                onPressed: () {
                  widget.controller.workspaceState.retry();
                  setState(() {});
                },
                child: const Text('Retry draft save'),
              ),
          ],
        ),
      ],
      scrolls: false,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Paste your rows, then review the columns before importing.',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter): review,
                    const SingleActivator(LogicalKeyboardKey.numpadEnter):
                        review,
                  },
                  child: TextField(
                    key: const ValueKey('paste-roster'),
                    controller: text,
                    autofocus: true,
                    expands: true,
                    minLines: null,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: const InputDecoration(
                      helperText:
                          'Enter to review · Shift+Enter for a new line',
                      helperMaxLines: 2,
                    ),
                    onChanged: (v) {
                      widget.controller.workspaceState.write('import-draft', v);
                      setState(() {});
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
