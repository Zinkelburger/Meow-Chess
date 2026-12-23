import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/history.dart' show describeChanges;
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/history_panel.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/ui/workspace.dart';
import '../support.dart';
import 'inter.dart';

void main() {
  setUpAll(loadInter);

  Future<void> mount(WidgetTester tester, TournamentController c) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Workspace(
          controller: c,
          path: ':memory:',
          onClose: () {},
          onTheme: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('history panel reviews a step and restores it', (tester) async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final paired = c.graph.head!;
    final games = c.event!.games.toList();
    c.recordResult(games[0].id, Outcome.whiteWin);
    c.recordResult(games[1].id, Outcome.draw);
    await mount(tester, c);
    await tester.tap(find.byTooltip('History (Ctrl+H)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('history-graph')), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('history-$paired')));
    await tester.pumpAndSettle();
    // Consequences are listed before the button that commits them.
    expect(find.text('Removes recorded play'), findsOneWidget);
    expect(find.text('Quad 1 round 1: 2 results'), findsOneWidget);
    expect(find.text('Undoes 2 changes'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Removes recorded play')).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('history-restore'))).dy,
      ),
    );
    expect(find.byType(Dialog), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('history-restore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('history-restore')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(c.graph.head, paired);
    expect(c.event!.games.every((g) => g.outcome == Outcome.unreported), true);

    // Ctrl+Shift+Z steps forward along the line just left.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pumpAndSettle();
    expect(c.event!.games.first.outcome, Outcome.whiteWin);

    // Arrow keys only choose; the event moves on Enter.
    await tester.tap(find.byKey(ValueKey('history-${c.graph.head}')));
    await tester.pumpAndSettle();
    final head = c.graph.head;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(c.graph.head, head);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.graph.head, isNot(head));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });
  testWidgets(
    'details stay under their change and undone changes can come back',
    (tester) async {
      final c = fixture();
      addTearDown(c.dispose);
      final fork = c.graph.head!;
      c.reserveBye('p0', 3, 1);
      final first = c.graph.head!;
      c.reserveBye('p1', 3, 1);
      final tip = c.graph.head!;
      c.restore(fork);
      c.reserveBye('p2', 3, 1);
      final current = c.graph.head!;
      await mount(tester, c);
      await tester.tap(find.byTooltip('History (Ctrl+H)'));
      await tester.pumpAndSettle();
      expect(find.text('Player 02: Round 3 bye (0.5 pt)'), findsOneWidget);
      expect(find.textContaining('2 undone changes, kept · '), findsOneWidget);
      expect(find.text('Now'), findsOneWidget);
      expect(find.byKey(ValueKey('history-$tip')), findsNothing);
      expect(find.byKey(ValueKey('history-details-$current')), findsNothing);

      await tester.tap(find.byKey(ValueKey('history-branch-$first')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('history-$tip')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('history-$tip')));
      await tester.pumpAndSettle();
      final details = find.byKey(ValueKey('history-details-$tip'));
      expect(find.text('Undoes 1 change'), findsOneWidget);
      expect(find.text('Brings back 2 changes'), findsOneWidget);
      expect(
        find.descendant(
          of: details,
          matching: find.text('Player 02: Round 3 bye (0.5 pt)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: details,
          matching: find.text('Player 00: Round 3 bye (0.5 pt)'),
        ),
        findsOneWidget,
      );
      // No transaction numbers or git words reach the TD.
      final history = find.byKey(const ValueKey('history-graph'));
      for (final word in ['#', 'operation', 'branch', 'Transaction']) {
        expect(
          find.descendant(of: history, matching: find.textContaining(word)),
          findsNothing,
        );
      }
      expect(
        tester.getTopLeft(details).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(ValueKey('history-$tip'))).dy - 1,
        ),
      );
      expect(find.text('THIS STEP'), findsNothing);

      expect(find.text('Switch to this version'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('history-restore')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-restore')));
      await tester.pumpAndSettle();
      expect(c.graph.head, tip);
      expect(c.event!.player('p0').byes[3], 1);
      expect(c.event!.player('p1').byes[3], 1);
      expect(c.event!.player('p2').byes, isEmpty);
      expect(find.byKey(ValueKey('history-branch-$current')), findsOneWidget);
      expect(c.graph.nodes.containsKey(current), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    'keyboard review scrolls inline details and Escape collapses them',
    (tester) async {
      final c = fixture();
      addTearDown(c.dispose);
      for (var i = 0; i < 24; i++) {
        c.savePlayer(c.event!.player('p0').copy(notes: 'Note $i'));
      }
      final current = c.graph.head!;
      await mount(tester, c);
      await tester.tap(find.byTooltip('History (Ctrl+H)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('history-$current')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 15; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      final selected = current - 15;
      expect(
        find.byKey(ValueKey('history-$selected')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('history-details-$selected')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('history-details-$selected')), findsNothing);
      expect(c.graph.head, current);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    'an Undo with consequences opens History on that step instead of a dialog',
    (tester) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      final id = c.event!.sections.first.id;
      c.post((await tester.runAsync(() => c.propose(sectionId: id)))!);
      for (final g in c.event!.sections.first.rounds.first.games) {
        c.recordResult(g.id, Outcome.whiteWin);
      }
      c.post((await tester.runAsync(() => c.propose(sectionId: id)))!);
      final game = c.event!.games.first;
      c.correctResult(c.reviewResult(game.id), Outcome.draw);
      final corrected = c.graph.head!, back = c.graph.back!;
      await mount(tester, c);
      expect(find.byKey(const ValueKey('history-graph')), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(c.graph.head, corrected);
      expect(
        find.byKey(ValueKey('history-details-$corrected')),
        findsOneWidget,
      );
      expect(
        find.text('An earlier result changes while later rounds stay paired'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('history-restore')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-restore')));
      await tester.pumpAndSettle();
      expect(c.graph.head, back);
      expect(c.event!.games.first.outcome, Outcome.whiteWin);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  group('going back by recovery point', () {
    testWidgets(
      'a recovery point selects its version, then Return to latest comes back',
      (tester) async {
        final c = fixture(format: Format.swiss);
        addTearDown(c.dispose);
        c.post((await tester.runAsync(() => c.propose()))!);
        for (final g in c.event!.games) {
          c.recordResult(g.id, Outcome.draw);
        }
        final newest = c.graph.head;
        await mount(tester, c);
        await tester.tap(find.byTooltip('History (Ctrl+H)'));
        await tester.pumpAndSettle();
        final point = c.recoveryPoints().firstWhere(
          (p) => p.mark.title == 'Before round 1 pairings',
        );
        expect(find.text('Recovery points (2)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('history-points')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('history-earlier')), findsNothing);
        await tester.tap(
          find.byKey(
            ValueKey('history-point-${point.node}-${point.mark.title}'),
          ),
        );
        await tester.pumpAndSettle();
        // Choosing only shows the version: what it holds and what it removes.
        expect(c.graph.head, newest);
        expect(find.text('Removes recorded play'), findsOneWidget);
        expect(find.text('Quad 1: not paired yet'), findsNothing);
        await tester.ensureVisible(find.text('At this point'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-standing')));
        await tester.pumpAndSettle();
        expect(find.text('Quad 1: not paired yet'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey('history-restore')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-restore')));
        await tester.pumpAndSettle();
        expect(c.graph.head, point.node);
        expect(c.event!.sections.every((s) => s.rounds.isEmpty), isTrue);

        // The newest version is one press away, from the top of History.
        await tester.drag(
          find.byKey(const ValueKey('history-graph')),
          const Offset(0, 2000),
        );
        await tester.pumpAndSettle();
        expect(find.text('The event is on an earlier version'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('history-return')));
        await tester.pumpAndSettle();
        expect(c.graph.head, newest);
        expect(c.event!.games.every((g) => g.outcome == Outcome.draw), isTrue);
        expect(find.byKey(const ValueKey('history-earlier')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets(
      'Return to latest reviews a result later rounds were paired on',
      (tester) async {
        final c = fixture(format: Format.swiss);
        addTearDown(c.dispose);
        final section = c.event!.sections.first.id;
        c.post((await tester.runAsync(() => c.propose(sectionId: section)))!);
        for (final g in c.event!.sections.first.rounds.single.games) {
          c.recordResult(g.id, Outcome.whiteWin);
        }
        c.post((await tester.runAsync(() => c.propose(sectionId: section)))!);
        final early = c.event!.sections.first.rounds.first.games.first.id;
        expect(c.correctionHasDependencies(early), isTrue);
        c.correctResult(c.reviewResult(early), Outcome.blackWin);
        final newest = c.graph.head;
        // Back to before the correction: nothing played is lost by
        // returning, but round 2 was paired on the result it changes.
        c.undo(acceptLosses: true);
        final back = c.graph.head;
        expect(c.lossesTo(newest!), isEmpty);
        await mount(tester, c);
        await tester.tap(find.byTooltip('History (Ctrl+H)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-return')));
        await tester.pumpAndSettle();
        expect(c.graph.head, back);
        expect(
          find.text('An earlier result changes while later rounds stay paired'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets('the status line says what Undo did and offers Redo', (
      tester,
    ) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      c.post((await tester.runAsync(() => c.propose()))!);
      final game = c.event!.games.first;
      c.recordResult(game.id, Outcome.whiteWin);
      await mount(tester, c);
      expect(find.byKey(const ValueKey('status-moved')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('undo')));
      await tester.pumpAndSettle();
      expect(c.event!.games.first.outcome, Outcome.unreported);
      final moved = tester.widget<Text>(
        find.byKey(const ValueKey('status-moved')),
      );
      expect(moved.data, startsWith('Undid: '));
      expect(moved.data, contains('1–0'));
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('status-move-back')));
      await tester.pumpAndSettle();
      expect(c.event!.games.first.outcome, Outcome.whiteWin);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('status-moved'))).data,
        startsWith('Redid: '),
      );
      // The next change ends the report.
      c.recordResult(c.event!.games.last.id, Outcome.draw);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('status-moved')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('undone groups say when their work was done', (tester) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      c.post((await tester.runAsync(() => c.propose()))!);
      final [a, b, ...] = c.event!.games.toList();
      c.recordResult(a.id, Outcome.whiteWin);
      c.undo();
      c.recordResult(b.id, Outcome.draw);
      await mount(tester, c);
      await tester.tap(find.byTooltip('History (Ctrl+H)'));
      await tester.pumpAndSettle();
      final time = historyTime(
        c.graph.nodes[c.graph.branches.values.single.single]!.timestamp,
      );
      expect(find.text('1 undone change, kept · $time'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('history-keys')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('history-graph')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.textContaining('Ctrl+Z undo'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  testWidgets('the key legend names the platform\'s undo shortcut', (
    tester,
  ) async {
    final c = fixture();
    addTearDown(c.dispose);
    Future<String> legend() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [HistoryPanel(controller: c, onClose: () {})],
            ),
          ),
        ),
      );
      return tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('history-keys')),
              matching: find.byType(Text),
            ),
          )
          .data!;
    }

    expect(await legend(), contains('Ctrl+Z undo'));
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      expect(await legend(), contains('⌘Z undo'));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Ctrl+H lets the arrows choose a change at once, and returns the '
      'cursor as it closes', (tester) async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final games = c.event!.games.toList();
    c.recordResult(games[0].id, Outcome.whiteWin);
    c.recordResult(games[1].id, Outcome.draw);
    await mount(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final box = find.byKey(ValueKey('score-${games[2].id}-w'));
    await tester.tap(box);
    await tester.pumpAndSettle();
    final cursor = FocusManager.instance.primaryFocus;
    Future<void> history() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await history();
    final head = c.graph.head!, before = c.event!.encode();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('history-details-${c.graph.nodes[head]!.parent}')),
      findsOneWidget,
    );
    expect(c.event!.encode(), before);
    // Esc leaves the choice, then the panel.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(HistoryPanel), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(cursor));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a step opens with its button in view, and does not repeat its '
      'row', (tester) async {
    final c = fixture(count: 24, format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    for (final g in c.event!.games.toList()) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
    await mount(tester, c);
    tester.view.physicalSize = const Size(1366, 768);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('History (Ctrl+H)'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('history-undo-result')).hitTestable(),
        findsOneWidget,
        reason: 'step $i',
      );
      expect(
        find.byKey(const ValueKey('history-restore')).hitTestable(),
        findsOneWidget,
        reason: 'step $i',
      );
      // The players and the score are the row's own title.
      expect(find.text('What changed'), findsNothing);
      expect(find.textContaining('— →'), findsNothing);
    }
    // Enter on a button of the row presses it; it does not move the event.
    final head = c.graph.head;
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(const ValueKey('history-undo-result')),
          matching: find.text('Fix this result'),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.graph.head, head);
    expect(find.byType(HistoryPanel), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('a correction shows its whole note once chosen', (tester) async {
    const note =
        'Both players confirmed that Black had claimed a draw by repetition '
        'before the flag fell.';
    final c = fixture();
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final g = c.event!.games.first;
    c.recordResult(g.id, Outcome.whiteWin);
    c.correctResult(c.reviewResult(g.id), Outcome.draw, reason: note);
    await mount(tester, c);
    await tester.tap(find.byTooltip('History (Ctrl+H)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('history-${c.graph.head}')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(ValueKey('history-details-${c.graph.head}')),
        matching: find.textContaining(note),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a recovery point offers only the way back to it', (
    tester,
  ) async {
    final c = fixture(count: 9, format: Format.swiss);
    addTearDown(c.dispose);
    for (var round = 0; round < 2; round++) {
      c.post((await tester.runAsync(() => c.propose()))!);
      for (final s in c.event!.sections) {
        for (final g in s.rounds.last.games) {
          c.recordResult(g.id, Outcome.whiteWin);
        }
      }
    }
    await mount(tester, c);
    await tester.tap(find.byTooltip('History (Ctrl+H)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('history-points')));
    await tester.pumpAndSettle();
    final point = c.recoveryPoints().firstWhere((p) => p.mark.round == 2);
    await tester.tap(
      find.byKey(ValueKey('history-point-${point.node}-${point.mark.title}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Removes recorded play'), findsOneWidget);
    expect(find.text('Fix this result'), findsNothing);
    final back = find.byKey(const ValueKey('history-restore'));
    expect(tester.widget(back), isA<FilledButton>());

    // Chosen as a change, the same row still offers to fix its result, and
    // the warning stands with the button it is about.
    await tester.tap(find.byKey(ValueKey('history-${point.node}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('history-${point.node}')));
    await tester.pumpAndSettle();
    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(
      top(find.text('Fix this result')),
      lessThan(top(find.text('Removes recorded play'))),
    );
    expect(top(find.text('Removes recorded play')), lessThan(top(back)));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });

  test('one board and one bye are not counted as several', () {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    final e = c.event!, s = e.sections.single;
    final after = e.copy(
      sections: [
        s.copy(
          rounds: [
            Round(
              number: 1,
              games: [Game(id: 'g', white: 'p0', black: 'p1', board: 1)],
              byes: const [ByeAward('p2', 2, 'Bye')],
            ),
          ],
        ),
      ],
    );
    expect(
      describeChanges(e, after),
      contains('${s.name} round 1 paired (1 board, 1 bye)'),
    );
  });
}
