import 'dart:io' show FileSystemException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/diagnostics.dart';
import '../application/failures.dart';

class FieldSpec {
  const FieldSpec(
    this.key,
    this.label, {
    this.lines = 1,
    this.required = false,
    this.secret = false,
    this.checkbox = false,
    this.enabled = true,
    this.options,
    this.note,
  });
  final String key, label;
  final int lines;
  final bool required, secret, checkbox, enabled;

  /// Muted advice under a text field for its current value, such as the
  /// rule 5E2 delay hint; null shows nothing.
  final String? Function(String value)? note;

  /// Stored value → displayed label. When set, the field is a drop-down.
  final Map<String, String>? options;
}

bool _refusedChange = false;

/// Takes the error bar away, as the event it is about closes or another one
/// opens.
void clearFailure(BuildContext context) =>
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();

/// Takes away an error that a change was refused, now that one was saved.
/// Any other problem stays until it is dismissed.
void changeSaved(BuildContext context) {
  if (_refusedChange) clearFailure(context);
}

/// Shows a problem until it is dismissed: errors must not time out before
/// a TD who was helping a player gets back to the screen.
void showFailure(BuildContext context, Object error) {
  // A message in words is about a file or a printer; the rest are what the
  // event said when it refused a change.
  _refusedChange = error is! String && error is! FileSystemException;
  final message = plainMessage(error);
  Diagnostics.record(
    'error notification',
    'shown',
    error: error,
    context: {'message': message},
  );
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  final colors = Theme.of(context).colorScheme;
  messenger.showSnackBar(
    SnackBar(
      content: Row(
        children: [
          Icon(Icons.error_outline, color: colors.onError, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: TextStyle(color: colors.onError)),
          ),
          IconButton(
            tooltip: 'Copy error message',
            icon: const Icon(Icons.content_copy, size: 20),
            color: colors.onError,
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: message));
              } catch (e, stack) {
                Diagnostics.record(
                  'copy error message',
                  'failed',
                  error: e,
                  stack: stack,
                );
              }
            },
          ),
        ],
      ),
      backgroundColor: colors.error,
      closeIconColor: colors.onError,
      persist: true,
      showCloseIcon: true,
    ),
    snackBarAnimationStyle: AnimationStyle.noAnimation,
  );
}
