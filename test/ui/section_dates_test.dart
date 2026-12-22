import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/section_panel.dart';
import 'package:meow_chess/ui/theme.dart';

import '../support.dart';

const _first = ValueKey('field-startDate'), _last = ValueKey('field-endDate');

Future<void> _mount(WidgetTester tester, TournamentController c) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: meowTheme(Brightness.light),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: sectionSettingsPanel(c, c.event!.sections.first.id, () {}),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a section of a longer event may have days of its own', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    c.change('Dates', c.event!.copy(date: '2026-10-09', endDate: '2026-10-11'));
    await _mount(tester, c);
    Section section() => c.event!.sections.first;

    // The last day before the first is refused beside the fields.
    await tester.enterText(find.byKey(_first), '2026-10-11');
    await tester.enterText(find.byKey(_last), '2026-10-10');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('field-endDate-problem')), findsOneWidget);
    expect(section().startDate, isEmpty);

    await tester.enterText(find.byKey(_first), '2026-10-10');
    await tester.enterText(find.byKey(_last), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect((section().startDate, section().endDate), ('2026-10-10', ''));
    expect(section().lastDay(c.event!), '2026-10-11');
    c.undo();
    expect(section().startDate, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an event of one day has no section dates to set', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    c.change('Dates', c.event!.copy(date: '2026-10-09', endDate: ''));
    await _mount(tester, c);
    expect(find.byKey(_first), findsNothing);
    expect(find.byKey(const ValueKey('field-timeControl')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
