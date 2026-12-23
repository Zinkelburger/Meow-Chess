// The notice that says what just changed, with Undo: it leaves by itself,
// never offers an Undo that would do something else or nothing, stays with
// its own event, and covers neither a board nor the status line.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/ui/workspace.dart';
import 'package:meow_chess/ui/workspace_status.dart';

import '../support.dart';
import 'workspace_host.dart';

final notice = find.byKey(const ValueKey('undo-notice'));
final undo = find.byKey(const ValueKey('undo-notice-undo'));

void main() {
  Outcome outcome(TournamentController c, String id) =>
      c.event!.games.firstWhere((g) => g.id == id).outcome;

  Future<TournamentController> paired(WidgetTester tester) async {
    final c = fixture(count: 12, format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    return c;
  }

  /// Replaces the first board's win by a loss from the keyboard.
  Future<Game> overwrite(WidgetTester tester, TournamentController c) async {
    final g = c.event!.sections.first.rounds.last.games.first;
    if (g.outcome == Outcome.unreported) {
      c.recordResult(g.id, Outcome.whiteWin);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(ValueKey('score-${g.id}-w')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    await tester.pump();
    expect(outcome(c, g.id), Outcome.blackWin);
    expect(notice, findsOneWidget);
    return g;
  }

  Future<void> pairings(WidgetTester tester) async {
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
  }

  testWidgets('it leaves after a while', (tester) async {
    final c = await paired(tester);
    await mountWorkspace(tester, c);
    await pairings(tester);
    await overwrite(tester, c);
    await tester.pump(NoticeSlot.stays - const Duration(seconds: 1));
    expect(notice, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(notice, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('any later change takes it away, and Undo in the top bar too', (
    tester,
  ) async {
    final c = await paired(tester);
    await mountWorkspace(tester, c);
    await pairings(tester);
    final g = await overwrite(tester, c);
    c.savePlayer(c.event!.player('p0').copy(notes: 'Later'));
    await tester.pump();
    expect(notice, findsNothing);

    c.undo();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('score-${g.id}-w')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pump();
    expect(notice, findsOneWidget);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(outcome(c, g.id), Outcome.blackWin);
    expect(notice, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('its Undo takes back that change once', (tester) async {
    final c = await paired(tester);
    await mountWorkspace(tester, c);
    await pairings(tester);
    final g = await overwrite(tester, c);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(outcome(c, g.id), Outcome.whiteWin);
    expect(notice, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing the event takes it along, and another event opens '
      'without it', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final first = await paired(tester), second = fixture(count: 4);
    addTearDown(second.dispose);
    final open = ValueNotifier<TournamentController?>(first);
    addTearDown(open.dispose);
    var clicks = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: ValueListenableBuilder(
          valueListenable: open,
          builder: (_, c, _) => c == null
              ? Scaffold(
                  body: TextButton(
                    onPressed: () => clicks++,
                    child: const Text('Start screen'),
                  ),
                )
              : Workspace(
                  key: ObjectKey(c),
                  controller: c,
                  path: ':memory:',
                  onClose: () => open.value = null,
                  onTheme: () {},
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await pairings(tester);
    await overwrite(tester, first);
    await tester.tap(find.byKey(const ValueKey('close-event')));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.text('Start screen'));
    expect(clicks, 1);

    open.value = first;
    await tester.pumpAndSettle();
    await overwriteAgain(tester, first);
    open.value = second;
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in const [
    Size(1400, 900),
    Size(1366, 768),
    Size(1050, 768),
    Size(960, 640),
    Size(910, 512),
  ]) {
    testWidgets('at ${size.width.toInt()} wide it covers no control and moves '
        'nothing', (tester) async {
      final c = await paired(tester);
      await mountWorkspace(tester, c, size: size);
      await pairings(tester);
      final g = c.event!.sections.first.rounds.last.games.first;
      final box = find.byKey(ValueKey('score-${g.id}-w'));
      await tester.tap(box);
      // A typed result may scroll a low window to the boards that follow;
      // from there on, only the notice is new.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      await tester.tap(box);
      await tester.pumpAndSettle();
      Map<String, Rect> places() => {
        for (final key in [
          'status-bar',
          'status-backup',
          'board-column-header',
          'round-line',
          'event-details',
          'undo',
          'section-chip-all',
        ])
          if (find.byKey(ValueKey(key)).evaluate().isNotEmpty)
            key: tester.getRect(find.byKey(ValueKey(key))),
        for (final page in ['Players', 'Pairings', 'Export'])
          page: tester.getRect(find.widgetWithText(TextButton, page).first),
      };
      final before = places();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
      await tester.pump();
      await tester.pump();
      expect(places(), before);
      final at = tester.getRect(notice);
      expect(at.width, greaterThan(200));
      expect((Offset.zero & size).contains(at.bottomRight), isTrue);
      for (final MapEntry(:key, :value) in before.entries) {
        // Scrolled off the page's top, the heading is not there to cover.
        if (key == 'round-line' &&
            value.top < before['section-chip-all']!.bottom) {
          continue;
        }
        expect(at.overlaps(value), isFalse, reason: key);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

/// The first board's result replaced once more, to bring the notice back.
Future<void> overwriteAgain(WidgetTester tester, TournamentController c) async {
  final g = c.event!.sections.first.rounds.last.games.first;
  await tester.tap(find.byKey(ValueKey('score-${g.id}-w')));
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
  await tester.pump();
  await tester.pump();
  expect(notice, findsOneWidget);
}
