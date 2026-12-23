import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

/// Undo that has to ask first: it names the change it takes back, and takes
/// back that one alone.
void main() {
  setUpAll(loadInter);

  final undo = find.byKey(const ValueKey('undo'));
  final history = find.byKey(const ValueKey('history-graph'));
  final move = find.byKey(const ValueKey('history-restore'));

  /// Round 2 of one section is up, and a result of its round 1 was put right
  /// just after a draw came in from another section.
  Future<({TournamentController c, Game wrong, Game draw})> corrected(
    WidgetTester tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [a, b] = [for (final s in c.event!.sections) s.id];
    Future<void> pair(String id) async =>
        c.post((await tester.runAsync(() => c.propose(sectionId: id)))!);
    await pair(a);
    for (final g in c.event!.sections.first.rounds.single.games) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
    await pair(a);
    await pair(b);
    final draw = c.event!.sections.last.rounds.single.games.first;
    c.recordResult(draw.id, Outcome.draw);
    final wrong = c.event!.sections.first.rounds.first.games.first;
    c.correctResult(c.reviewResult(wrong.id), Outcome.blackWin);
    return (c: c, wrong: wrong, draw: draw);
  }

  String players(TournamentController c, Game g) =>
      '${c.event!.player(g.white).name} – ${c.event!.player(g.black).name}';

  /// The words on the button that moves the event.
  String label(WidgetTester tester) => tester
      .widget<Text>(find.descendant(of: move, matching: find.byType(Text)))
      .data!
      .replaceAll('\uFEFF', '');

  Outcome now(TournamentController c, Game g) =>
      c.event!.games.firstWhere((x) => x.id == g.id).outcome;

  testWidgets('it names the change, and its one blue button takes it back', (
    tester,
  ) async {
    final (:c, :wrong, :draw) = await corrected(tester);
    final head = c.graph.head!, back = c.graph.back!;
    await mountWorkspace(tester, c, size: const Size(1366, 768));

    void asked(String words) {
      expect(label(tester), words);
      expect(move.hitTestable(), findsOneWidget);
      expect(tester.widget(move), isA<FilledButton>());
      expect(
        find.descendant(of: history, matching: find.byType(FilledButton)),
        findsOneWidget,
      );
      expect(find.text('Fix this result'), findsNothing);
      expect(
        find.text('An earlier result changes while later rounds stay paired'),
        findsOneWidget,
      );
    }

    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(c.graph.head, head);
    asked('Undo ${players(c, wrong)} 0–1');
    // Under the change itself, not under the one before it.
    expect(find.byKey(ValueKey('history-details-$head')), findsOneWidget);
    expect(find.byKey(ValueKey('history-details-$back')), findsNothing);

    // Put away with Esc, it asks again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(move, findsNothing);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    asked('Undo ${players(c, wrong)} 0–1');

    await tester.tap(move);
    await tester.pumpAndSettle();
    expect(c.graph.head, back);
    expect((now(c, wrong), now(c, draw)), (Outcome.whiteWin, Outcome.draw));

    await tester.tap(find.byKey(const ValueKey('redo')));
    await tester.pumpAndSettle();
    asked('Redo ${players(c, wrong)} 0–1');
    await tester.tap(move);
    await tester.pumpAndSettle();
    expect(c.graph.head, head);

    // A change chosen in the list still offers to fix its own result.
    await tester.tap(find.byKey(ValueKey('history-$back')));
    await tester.pumpAndSettle();
    expect(find.text('Fix this result'), findsOneWidget);
    expect(label(tester), 'Go back to here');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a half-typed form is saved first, and Undo stops there', (
    tester,
  ) async {
    final (:c, :wrong, draw: _) = await corrected(tester);
    final head = c.graph.head!;
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.byKey(const ValueKey('event-details')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('event-venue')),
      'Scout hall',
    );
    await tester.pump();

    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(c.event!.venue, 'Scout hall');
    expect(c.graph.back, head);
    expect(now(c, wrong), Outcome.blackWin);
    expect(history, findsNothing);
    expect(find.text('Saved the event details.'), findsOneWidget);

    // Undo now means the venue; the correction is asked about on its own.
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect((c.graph.head, c.event!.venue), (head, ''));
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(label(tester), 'Undo ${players(c, wrong)} 0–1');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
