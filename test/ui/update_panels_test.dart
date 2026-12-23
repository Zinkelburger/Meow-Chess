import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/infrastructure/roster_import.dart';
import 'package:meow_chess/ui/update_panels.dart';
import 'package:meow_chess/ui/help_panel.dart';
import '../support.dart';

void main() {
  testWidgets(
    'website import waits for confirmation and saves a reusable source',
    (tester) async {
      final c = fixture(count: 4);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WebRosterPanel(
              controller: c,
              onClose: () {},
              loader: (_) async => parseRoster(
                'Name,USCF ID,Rating,Note\nNew Player,99887766,1200,Arriving late',
              ),
            ),
          ),
        ),
      );
      final urlField = tester.widget<TextField>(
        find.byKey(const ValueKey('roster-url')),
      );
      expect(urlField.controller!.text, isEmpty);
      expect(urlField.decoration!.hintText, isNull);
      expect(rosterRefreshLabel(c.event!), 'Refresh from URL');
      await tester.enterText(
        find.byKey(const ValueKey('roster-url')),
        'https://example.org/entries',
      );
      await tester.tap(find.text('Fetch updates'));
      await tester.pumpAndSettle();
      expect(c.event!.players.length, 4);
      // One count and one button: no rounds question, no row to untick.
      expect(find.text('1 new player'), findsOneWidget);
      expect(find.byType(PlainCheckRow), findsNothing);
      expect(
        find.byKey(const ValueKey('web-new-section-rounds')),
        findsNothing,
      );
      final confirm = find.text('Add 1 player');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(c.event!.players.length, 5);
      expect(c.event!.players.last.registrationNote, 'Arriving late');
      expect(c.event!.rosterSource['url'], 'https://example.org/entries');
      expect(
        rosterRefreshLabel(c.event!),
        'Refresh from https://example.org/entries',
      );
      expect(
        c.event!.players.last.ratingEvidence['kind'],
        'self-reported registration',
      );
    },
  );
  testWidgets('offline help searches article text and opens quad explanation', (
    tester,
  ) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HelpPanel(controller: c, onClose: () {}),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('help-search')),
      'extra black',
    );
    await tester.pumpAndSettle();
    expect(find.text('How quads are paired'), findsOneWidget);
    await tester.tap(find.text('How quads are paired'));
    await tester.pumpAndSettle();
    expect(find.text('Why did I get an extra Black?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
