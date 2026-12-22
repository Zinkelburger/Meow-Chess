import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/round_facts.dart';
import 'package:meow_chess/ui/panels.dart';
import 'package:meow_chess/ui/scoreboard_panel.dart';

import '../support.dart';
import 'workspace_host.dart';

/// A quad's schedule is known before any of it is posted, and the boards
/// show it; so do Find player and the scoreboard.
void main() {
  testWidgets('Find player says where a quad player sits in round 1', (
    tester,
  ) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final quad = c.event!.sections.single;
    expect(quad.rounds, isEmpty);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LookupPanel(controller: c, onClose: () {}),
        ),
      ),
    );
    final first = c.pairingEvent.sections.single.rounds.first;
    for (final id in quad.players) {
      final seat = roundSeats(first, id).single;
      await tester.enterText(
        find.byKey(const ValueKey('lookup-query')),
        '#${pairingNumbers(c.event!, quad)[id]}',
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('lookup-$id')),
          matching: find.textContaining(
            'Board ${seat.game.board} · ${seat.white ? 'White' : 'Black'}',
          ),
        ),
        findsOneWidget,
        reason: id,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the scoreboard has the round the boards show', (tester) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    await tester.tap(find.byKey(const ValueKey('scoreboard')));
    await tester.pumpAndSettle();
    final board = tester
        .widget<ScoreboardPanel>(find.byType(ScoreboardPanel))
        .scoreboard;
    expect(c.event!.sections.single.rounds, isEmpty);
    expect(board.event()!.sections.single.rounds, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
