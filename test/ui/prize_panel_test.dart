import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/prizes.dart';
import 'package:meow_chess/ui/prize_panel.dart';
import 'package:meow_chess/ui/theme.dart';

import '../support.dart';

void main() {
  testWidgets('prize rows edit in place, apply at once and undo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture();
    final section = c.event!.sections.first;
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              child: PrizeTablePanel(
                controller: c,
                sectionId: section.id,
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    PrizeTable table() => c.event!.sections.first.prizes;
    expect(find.text('No prizes yet.'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);

    await tester.tap(find.byKey(const ValueKey('add-prize')));
    await tester.pumpAndSettle();
    expect(table().list, hasLength(1));
    expect(c.graph.nodes[c.graph.head]!.action, 'Edit prizes for Quad 1');
    final id = table().list.single.id;

    // Every entrant of the quad can win a place prize.
    Text canWin() =>
        tester.widget<Text>(find.byKey(ValueKey('prize-can-win-$id')));
    expect(canWin().data, '4 entrants can win this');

    await tester.enterText(find.byKey(ValueKey('prize-cents-$id')), '150');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(table().list.single.cents, 15000);
    expect(find.text('1 prize · \$150 in cash'), findsOneWidget);

    await tester.enterText(find.byKey(ValueKey('prize-award-$id')), 'Medal');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(table().list.single.trophy, isTrue);
    expect(table().list.single.award, 'Medal');

    await chooseOption(tester, find.byKey(ValueKey('prize-kind-$id')), 'Under');
    expect(table().list.single.kind, PrizeKind.under);
    await tester.enterText(find.byKey(ValueKey('prize-max-$id')), '1800');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(table().list.single.max, 1800);
    expect(table().list.single.title, '1st Under 1800');

    // A bad amount stays in the panel; the saved table is untouched.
    await tester.enterText(find.byKey(ValueKey('prize-cents-$id')), 'lots');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('prize-error')), findsOneWidget);
    expect(table().list.single.cents, 15000);

    c.undo();
    await tester.pumpAndSettle();
    expect(table().list.single.max, 0);
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(ValueKey('prize-max-$id')),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text,
      '',
    );

    await tester.tap(find.byKey(ValueKey('remove-prize-$id')));
    await tester.pumpAndSettle();
    expect(table().list, isEmpty);
  });

  testWidgets(
    'the cursor waits in the first field, then in each new prize, and '
    'Done stays once for an amount it cannot save',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = fixture(count: 4);
      addTearDown(c.dispose);
      var closed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: meowTheme(Brightness.light),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: PrizeTablePanel(
                controller: c,
                sectionId: c.event!.sections.first.id,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      PrizeTable table() => c.event!.sections.first.prizes;
      tester.testTextInput.enterText('20');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(table().basedOn, 20);
      final add = find.byKey(const ValueKey('add-prize'));
      for (final cash in ['100', '50']) {
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pumpAndSettle();
        // The next one can be added without scrolling.
        expect(add.hitTestable(), findsOneWidget);
        tester.testTextInput.enterText(cash);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      expect([for (final p in table().list) p.cents], [10000, 5000]);
      // Redo brings a prize back without taking the cursor to it.
      final last = table().list.last.id;
      c
        ..undo()
        ..undo();
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      c.redo();
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('prize-cents-$last')), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      final done = find.byKey(const ValueKey('prizes-done'));
      await tester.enterText(find.byKey(ValueKey('prize-cents-$last')), 'lots');
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(closed, 0);
      expect(
        find.byKey(const ValueKey('prize-error')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(closed, 1);
      expect(table().list.last.cents, 0);
    },
  );

  testWidgets('class prizes are numbered in their own class', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture();
    final section = c.event!.sections.first;
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              child: PrizeTablePanel(
                controller: c,
                sectionId: section.id,
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    List<String> titles() => [
      for (final p in c.event!.sections.first.prizes.list) p.title,
    ];
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const ValueKey('add-prize')));
      await tester.pumpAndSettle();
    }
    expect(titles(), ['1st', '2nd', '3rd', '4th']);
    // The last two become the first and second prize of a class.
    for (final p in c.event!.sections.first.prizes.list.skip(2)) {
      final id = p.id;
      await chooseOption(
        tester,
        find.byKey(ValueKey('prize-kind-$id')),
        'Under',
      );
      await tester.enterText(find.byKey(ValueKey('prize-max-$id')), '2200');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    expect(titles(), ['1st', '2nd', '1st Under 2200', '2nd Under 2200']);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('a value typed into a prize field survives closing the panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture();
    final section = c.event!.sections.first;
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: open,
            builder: (context, shown, _) => shown
                ? Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 400,
                      child: PrizeTablePanel(
                        controller: c,
                        sectionId: section.id,
                        onClose: () => open.value = false,
                      ),
                    ),
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('prize-fund')), '250');
    // Closed while the field still has focus: no Enter, no blur first.
    open.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(PrizeTablePanel), findsNothing);
    expect(c.event!.sections.first.prizes.fundCents, 25000);
  });

  testWidgets('a section\'s prizes copy to the sections without any, as one '
      'undoable change', (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 12);
    addTearDown(c.dispose);
    final [first, second, third] = c.event!.sections;
    // The third section already has its own prizes and keeps them.
    c.change(
      'Third section prizes',
      c.event!.copy(
        sections: [
          first,
          second,
          third.copy(
            prizes: PrizeTable.fromJson({
              'list': [
                {'id': 'own', 'kind': 'place', 'place': 1, 'cents': 500},
              ],
            }),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: PrizeTablePanel(
              controller: c,
              sectionId: first.id,
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('copy-prizes')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('add-prize')));
    await tester.pumpAndSettle();
    final id = c.event!.sections.first.prizes.list.single.id;
    await tester.enterText(find.byKey(ValueKey('prize-award-$id')), 'Trophy');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Copy to 1 section without prizes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('copy-prizes')));
    await tester.pumpAndSettle();
    PrizeTable of(int i) => c.event!.sections[i].prizes;
    expect(of(1).list.single.award, 'Trophy');
    expect(of(1).list.single.id, isNot(id));
    expect(of(2).list.single.id, 'own');
    expect(find.byKey(const ValueKey('copy-prizes')), findsNothing);
    c.undo();
    expect(of(1).list, isEmpty);
  });
}
