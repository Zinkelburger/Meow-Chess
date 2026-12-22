import 'package:flutter/widgets.dart';

import '../domain/fide.dart' show fideModeDefault;

/// Whether FIDE features are offered, as chosen on this computer. Off, the
/// app is for US Chess alone: no FIDE choice in a section's settings and no
/// FIDE import on the start screen. An event that already has a FIDE-rated
/// section keeps everything that section needs either way.
class FideMode extends InheritedWidget {
  const FideMode({
    required this.on,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final bool on;
  final ValueChanged<bool> onChanged;

  static FideMode? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FideMode>();

  static bool of(BuildContext context) =>
      maybeOf(context)?.on ?? fideModeDefault;

  @override
  bool updateShouldNotify(FideMode old) => on != old.on;
}
