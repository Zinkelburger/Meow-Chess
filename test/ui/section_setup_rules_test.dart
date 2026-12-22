// A section is checked whole before anything is saved: a new one is made in
// one step or not at all, and an existing one can take any format.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/formats/bughouse_panel.dart';
import 'package:meow_chess/ui/new_section_panel.dart';

import '../support.dart';
import 'workspace_host.dart';

void main() {
  test('a section that cannot be configured is not made at all', () {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final before = c.event!;
    expect(
      () => c.createSections(
        [before.sections.first.players.first],
        format: Format.swiss,
        name: 'Reserve',
        configure: (event, s) => throw const TournamentException('No.'),
      ),
      throwsA(isA<TournamentException>()),
    );
    expect(c.event!.revision, before.revision);
    expect(
      c.event!.sections.map((s) => s.name),
      before.sections.map((s) => s.name),
    );
  });

  testWidgets('a new section with a wrong setting is not half made', (
    tester,
  ) async {
    final c = fixture(count: 8);
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final created = <List<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NewSectionPanel(
            controller: c,
            ticked: const {},
            onCreated: created.add,
            onClose: () {},
          ),
        ),
      ),
    );
    Finder field(String key) => find.byKey(ValueKey('new-section-$key'));
    final before = c.event!;
    await tester.tap(find.byKey(const ValueKey('pool-everyone')));
    await tester.enterText(field('name'), 'Open');
    await tester.enterText(field('rounds'), '4');
    await tester.pumpAndSettle();
    if (field('lastHalfByeRound').evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('section-group-byes')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(field('lastHalfByeRound'), '9');
    await tester.pumpAndSettle();
    final create = find.byKey(const ValueKey('create-section'));
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(created, isEmpty);
    expect(c.event!.revision, before.revision);
    // Put right, the same form makes the section in one step.
    await tester.enterText(field('lastHalfByeRound'), '3');
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(c.event!.revision, before.revision + 1);
    expect(c.event!.sections.single.byeRules.lastHalfByeRound, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a section can be made bughouse before anyone has a partner', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    final id = c.event!.sections.first.id;
    await tabMenu(tester, id, 'Rename / section settings…');
    await tester.tap(find.byKey(const ValueKey('field-other-format')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bughouse').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pumpAndSettle();
    expect(c.event!.sections.first.format, Format.bughouse);
    // Pairings is where the partnerships are formed.
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bughouse-partners')));
    await tester.pumpAndSettle();
    expect(find.byType(BughousePartnersPanel), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
