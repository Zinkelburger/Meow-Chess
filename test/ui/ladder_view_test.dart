import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller_core.dart'
    show LadderCommands;
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/history_panel.dart' show historyStep;
import 'package:meow_chess/ui/results_view.dart';
import 'package:meow_chess/ui/section_panel.dart'
    show applySectionValues, sectionValues;
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/ui/workspace_pages.dart';
import '../support.dart';

void main() {
  testWidgets('record a challenge inline, confirm with Undo, no dialogs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4, format: Format.ladder);
    addTearDown(c.dispose);
    final section = c.event!.sections.single;
    final [p0, p1, p2, p3] = section.players;
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) =>
                ResultsView(controller: c, sectionId: section.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ladder-table')), findsOneWidget);
    expect(find.text('Create pairings'), findsNothing);
    // Record is the only filled button, and it waits for a full challenge.
    expect(find.byType(FilledButton), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('ladder-record')))
          .onPressed,
      isNull,
    );

    await chooseOption(
      tester,
      find.byKey(const ValueKey('ladder-challenger')),
      '#4 ${c.event!.player(p3).name}',
    );
    await tester.tap(find.byKey(const ValueKey('ladder-defender')));
    await tester.pumpAndSettle();
    // Only the two places above are offered.
    expect(
      find.widgetWithText(MenuItemButton, '#1 ${c.event!.player(p0).name}'),
      findsNothing,
    );
    await tester.tap(
      find
          .widgetWithText(MenuItemButton, '#2 ${c.event!.player(p1).name}')
          .last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ladder-result-win')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ladder-record')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(c.event!.sections.single.players, [p0, p3, p1, p2]);
    expect(
      c.event!.sections.single.rounds.single.games.single.outcome,
      Outcome.blackWin,
    );
    expect(
      find.text('${c.event!.player(p3).name} moves to #2'),
      findsOneWidget,
    );
    expect(find.text('1–0 v. ${c.event!.player(p1).name}'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ladder-undo')));
    await tester.pumpAndSettle();
    expect(c.event!.sections.single.players, [p0, p1, p2, p3]);
    expect(c.event!.sections.single.rounds, isEmpty);
    expect(find.byKey(const ValueKey('ladder-undo')), findsNothing);
  });

  test('a ladder goes on as long as the evening, one line a game', () {
    final c = fixture(count: 4, format: Format.ladder);
    addTearDown(c.dispose);
    final s = c.event!.sections.single;
    // The same two all evening, far past the three rounds of the form.
    for (var i = 0; i < 40; i++) {
      c.recordLadderGame(s.id, 'p1', 'p0', Outcome.whiteWin);
    }
    expect(c.event!.sections.single.rounds, hasLength(40));
    expect(historyStep(c, c.graph.head!), (
      title: 'Player 00 – Player 01  1–0',
      context: '${s.name} · Challenge',
    ));
    // Another pair joins the latest games.
    c.recordLadderGame(s.id, 'p3', 'p2', Outcome.blackWin);
    expect(historyStep(c, c.graph.head!).title, 'Player 02 – Player 03  0–1');
    // The section's settings still save.
    final now = c.event!.sections.single;
    final edited = applySectionValues(c.event!, now, sectionValues(now));
    expect(edited.plannedRounds, 40);
  });

  test('a ladder is neither offered pairings nor counted as finished', () {
    final c = fixture(count: 8, format: Format.ladder);
    addTearDown(c.dispose);
    PairingOffer offer(Section? s) =>
        pairingOffer(c.event!, c.pairingEvent, s).offer;
    expect(offer(null), PairingOffer.none);
    expect(offer(c.event!.sections.first), PairingOffer.none);
    for (var i = 0; i < 4; i++) {
      c
        ..recordLadderGame(c.event!.sections[0].id, 'p1', 'p0', Outcome.draw)
        ..recordLadderGame(
          c.event!.sections[1].id,
          c.event!.sections[1].players[1],
          c.event!.sections[1].players[0],
          Outcome.draw,
        );
      expect(offer(null), PairingOffer.none);
      expect(offer(c.event!.sections.first), PairingOffer.none);
    }
    // Beside a Swiss, only the Swiss is counted.
    c.change(
      'Swiss',
      c.event!.copy(
        sections: [
          c.event!.sections.first,
          c.event!.sections.last.copy(
            format: Format.swiss,
            rounds: const [],
            plannedRounds: 3,
          ),
        ],
      ),
    );
    final state = pairingOffer(c.event!, c.pairingEvent, null).state!;
    expect(state.label, 'Create pairings · Round 1');
  });
}
