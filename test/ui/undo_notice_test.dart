// The notice that says what just changed, with Undo: it leaves by itself,
// never offers an Undo that would do something else or nothing, stays with
// its own event, and covers neither a board nor a control nor what the status
// bar says of the save.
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

  for (final brightness in Brightness.values) {
    testWidgets('its Undo can be read in the ${brightness.name} theme', (
      tester,
    ) async {
      final c = await paired(tester);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: meowTheme(brightness),
          home: Scaffold(
            body: Builder(
              builder: (inner) {
                context = inner;
                return NoticeSlot(controller: c, onUndo: () {});
              },
            ),
          ),
        ),
      );
      showUndoNotice(context, c, 'Changed');
      await tester.pump();
      final ink = tester
          .widget<TextButton>(undo)
          .style!
          .foregroundColor!
          .resolve({})!;
      final back =
          (tester.widget<Container>(notice).decoration! as BoxDecoration)
              .color!;
      final (a, b) = (ink.computeLuminance(), back.computeLuminance());
      expect((a + .05) / (b + .05), greaterThan(4.5));
      await tester.pumpWidget(const SizedBox());
    });
  }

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
      // A low window scrolls to the next boards as a result is typed. Let it,
      // so whatever moves after this is the notice's doing.
      await tester.tap(box);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(c.event!.games.first.outcome, Outcome.whiteWin);
      expect(notice, findsNothing);
      await tester.tap(box);
      await tester.pumpAndSettle();
      Map<String, Rect> places() => {
        for (final key in [
          'status-bar',
          'status-saved',
          'status-backup',
          'board-column-header',
          'round-line',
          'event-details',
          'undo',
          'section-chip-all',
          'sections-menu',
          'post-blocked',
          'page-players',
          'page-results',
          'page-reports',
        ])
          if (find.byKey(ValueKey(key)).evaluate().isNotEmpty)
            key: tester.getRect(find.byKey(ValueKey(key))),
      };
      final before = places();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
      await tester.pump();
      await tester.pump();
      // What the next step waits for is said anew, right-aligned.
      expect(
        {...places()}..remove('post-blocked'),
        {...before}..remove('post-blocked'),
      );
      final at = tester.getRect(notice);
      expect(at.width, greaterThan(200));
      expect((Offset.zero & size).contains(at.bottomRight), isTrue);
      // It lies in the status bar, over the file's path at most.
      final bar = before['status-bar']!;
      expect(bar.contains(at.topLeft), isTrue);
      expect(bar.expandToInclude(at), bar);
      for (final MapEntry(:key, :value) in before.entries) {
        if (key == 'status-bar') continue;
        // In a window this low the page scrolls to the board being entered,
        // and its heading passes under the notice like any scrolled text.
        if (key == 'round-line' && size.height < 600) continue;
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
