import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'workspace_host.dart';

void main() {
  for (final paired in [false, true]) {
    testWidgets('one Undo takes back a walk-up added to a section '
        '${paired ? 'already paired' : 'not paired yet'}', (tester) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      final section = c.event!.sections.first;
      if (paired) {
        c.post(
          (await tester.runAsync(() => c.propose(sectionId: section.id)))!,
        );
      }
      final head = c.graph.head, before = c.event!;
      await mountWorkspace(tester, c);
      await pickTab(tester, section.id);
      await tester.tap(find.text('Add player'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('panel-name')),
        'Abe Tansy',
      );
      await tester.enterText(
        find.byKey(const ValueKey('panel-rating')),
        '1444',
      );
      await tester.pump();
      final add = find.widgetWithText(FilledButton, 'Add');
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      final said = find.text('Added Abe Tansy to ${section.name}');
      expect(said, findsOneWidget);
      final abe = c.event!.players.last;
      void entered() {
        final s = c.event!.sectionOf(abe.id)!;
        expect(s.id, section.id);
        expect(
          [
            for (final r in s.rounds)
              for (final b in r.byes)
                if (b.player == abe.id) b.points,
          ],
          [if (paired) 1],
        );
      }

      entered();
      expect(c.graph.back, head);

      await tester.tap(find.byKey(const ValueKey('undo')));
      await tester.pumpAndSettle();
      expect(c.graph.head, head);
      expect(c.event!.players, hasLength(before.players.length));
      expect(c.event!.sections.first.players, before.sections.first.players);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('status-moved'))).data,
        'Undid: Added Abe Tansy to ${section.name}',
      );
      // Beside Add it would no longer be true.
      expect(find.byKey(const ValueKey('panel-added')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('redo')));
      await tester.pumpAndSettle();
      entered();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
