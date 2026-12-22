import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/paste_roster_panel.dart';

import '../support.dart';
import 'workspace_host.dart';

void main() {
  testWidgets('the paste form does not come back after its import', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Player tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Paste').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('paste-roster')),
      'Name,Rating,Section\nNew Player,1200,Novice',
    );
    await tester.pump();
    await tester.tap(find.text('Review import'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-roster-import')));
    await tester.pumpAndSettle();
    // The import started a section, so Set up opens for its rounds.
    expect(find.byKey(const ValueKey('set-up')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('set-up-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('set-up')), findsNothing);
    expect(find.byType(PasteRosterPanel), findsNothing);
    // Nor when the page is visited again.
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Players').first);
    await tester.pumpAndSettle();
    expect(find.byType(PasteRosterPanel), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
