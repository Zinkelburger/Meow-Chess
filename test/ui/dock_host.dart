import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/workspace_status.dart';

/// Opens the Print panel's More list, which holds everything but Print and
/// Save PDF.
Future<void> openPrintMore(WidgetTester tester) async {
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('print-more')));
  await tester.pump();
}

/// [child] under the workspace's place for notices, for tests that mount a
/// view without the workspace.
Widget withNotices(TournamentController c, Widget child) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    SizedBox(
      height: 36,
      child: NoticeSlot(controller: c, onUndo: c.undo),
    ),
    Expanded(child: child),
  ],
);

/// Hosts a view with the workspace's docked panel beside it, for tests that
/// mount a single view rather than the whole workspace.
class DockHost extends StatefulWidget {
  const DockHost({required this.child, super.key});
  final Widget child;
  @override
  State<DockHost> createState() => _DockHostState();
}

class _DockHostState extends State<DockHost> {
  final dock = DockController();

  @override
  void initState() {
    super.initState();
    dock.addListener(changed);
  }

  void changed() => setState(() {});

  @override
  void dispose() {
    dock
      ..removeListener(changed)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dock(
    controller: dock,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: widget.child),
        if (dock.panel != null) SizedBox(width: 384, child: dock.panel),
      ],
    ),
  );
}
