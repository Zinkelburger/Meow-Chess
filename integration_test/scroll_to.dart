import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scrolls [target] towards the middle of what it scrolls in. The tester's
/// own `ensureVisible` stops at the top edge, where a table's column heads
/// stay and would take the tap.
Future<void> scrollTo(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
}
