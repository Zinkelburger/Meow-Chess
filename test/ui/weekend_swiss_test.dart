// What a director running a weekend Swiss ran into: late entries, byes asked
// for after the pairings are up, a player who comes back, and the menus.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/domain/rating_update.dart';
import 'package:meow_chess/domain/round_facts.dart';
import 'package:meow_chess/ui/result_correction_panel.dart';
import 'package:meow_chess/ui/results_view.dart';
import 'package:meow_chess/ui/theme.dart' show PlainCheckbox;
import 'package:meow_chess/ui/workspace.dart' show postState;

import '../application/late_entry_test.dart' show finish, open, post, swiss;
import '../support.dart' show fixture;
import 'workspace_host.dart';

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> page(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).first);
  await tester.pumpAndSettle();
}

/// The player's name on the Players page or on the boards.
Future<void> rightClick(WidgetTester tester, Finder target) async {
  await tester.tapAt(
    tester.getCenter(target),
    buttons: kSecondaryButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

/// Adds "Late, Larry" to the paired section, rated [rating].
String enterLate(TournamentController c, {int rating = 0}) {
  c.savePlayer(
    Player(
      id: 'late',
      name: 'Late, Larry',
      rating: rating,
      memberId: '12999999',
      state: 'MA',
    ),
  );
  c.movePlayers(['late'], open(c).id);
  return 'late';
}

void planRounds(TournamentController c, int rounds) => c.change(
  'Set the rounds',
  c.event!.copy(sections: [open(c).copy(plannedRounds: rounds)]),
);

void main() {
  // The app's own font: the test font is twice as wide, and what fits is
  // part of the question here.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  group('a walk-up\'s rating', () {
    testWidgets('is typed right after the ID', (tester) async {
      final c = swiss();
      addTearDown(c.dispose);
      await tester.runAsync(() => post(c));
      await mountWorkspace(tester, c);
      await page(tester, 'Players');
      await pickTab(tester, open(c).id);
      await tester.tap(find.text('Add player').first);
      await tester.pumpAndSettle();
      for (final typed in ['Late, Larry', '12999999', '1550']) {
        tester.testTextInput.enterText(typed);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      String text(String field) =>
          tester.widget<TextField>(key('panel-$field')).controller!.text;
      expect(text('memberId'), '12999999');
      expect(text('rating'), '1550');
      // The ID's buttons come next, so the keyboard still reaches them.
      expect(
        Focus.of(tester.element(find.text('Find by name'))).hasFocus,
        isTrue,
      );
      final add = tester.getRect(find.widgetWithText(FilledButton, 'Add'));
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      final late = c.event!.players.last;
      expect((late.name, late.rating), ('Late, Larry', 1550));
      // Confirmed beside the button, which has not moved.
      expect(tester.getRect(find.widgetWithText(FilledButton, 'Add')), add);
      final said = find.text('Added Late, Larry to Open');
      expect(said.hitTestable(), findsOneWidget);
      expect(tester.getRect(said).top, lessThan(add.bottom));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('can be put right until they are paired', (tester) async {
      final c = swiss();
      addTearDown(c.dispose);
      await tester.runAsync(() => post(c));
      final late = enterLate(c);
      final numbers = pairingNumbers(c.event!, open(c));
      expect(numbers[late], 7);
      await mountWorkspace(tester, c);
      await page(tester, 'Players');
      bool locked() => tester.widget<TextField>(key('panel-rating')).readOnly;
      await tester.tap(find.text('Late, Larry'));
      await tester.pumpAndSettle();
      expect(locked(), isFalse);
      await tester.enterText(key('panel-rating'), '1850');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(c.event!.player(late).rating, 1850);
      // Second by rating, and still number 7: round 1 fixed the numbers.
      expect(pairingNumbers(c.event!, open(c)), numbers);
      finish(c);
      await tester.runAsync(() => post(c));
      await tester.pumpAndSettle();
      expect(
        open(c).rounds.last.games.any((g) {
          return g.white == late || g.black == late;
        }),
        isTrue,
      );
      expect(locked(), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    test(
      'stays for anyone paired, and where the ratings drew the schedule',
      () {
        final late = Player(id: 'late', name: 'Late', rating: 1500);
        final a = Player(id: 'a', name: 'A', rating: 1600);
        final b = Player(id: 'b', name: 'B', rating: 1400);
        bool fixed(
          Player p, {
          Format format = Format.swiss,
          bool fide = false,
        }) => pairingRatingFixed(
          Event(
            id: 'e',
            name: 'E',
            date: '2026-12-12',
            players: [a, b, late],
            sections: [
              Section(
                id: 's',
                name: 'S',
                players: const ['a', 'b', 'late'],
                format: format,
                fideRated: fide,
                rounds: [
                  Round(
                    number: 1,
                    games: [Game(id: 'g', white: 'a', black: 'b', board: 1)],
                    byes: const [ByeAward('late', 1, 'Late entry')],
                  ),
                ],
              ),
            ],
          ),
          p,
        );
        expect(fixed(late), isFalse);
        expect(fixed(a), isTrue);
        expect(fixed(b), isTrue);
        expect(fixed(late, fide: true), isTrue);
        expect(fixed(late, format: Format.roundRobin), isTrue);
      },
    );
  });

  test('Create pairings says how many notes nobody has dealt with', () {
    final c = swiss();
    addTearDown(c.dispose);
    expect(postState(c.event!, null).caution, isNull);
    c.change(
      'Notes',
      c.event!.copy(
        players: [
          for (final p in c.event!.players)
            p.id == 'p0' || p.id == 'p1'
                ? p.copy(registrationNote: 'Byes: 1')
                : p,
        ],
      ),
    );
    final state = postState(c.event!, null);
    expect(state.caution?.text, '2 registration notes not reviewed.');
    // Said, never a reason to hold the pairings back.
    expect(state.label, isNotNull);
    c.markNoteHandled('p0');
    expect(
      postState(c.event!, open(c)).caution?.text,
      '1 registration note not reviewed.',
    );
    c.markNoteHandled('p1');
    expect(postState(c.event!, null).caution, isNull);
  });

  testWidgets('a bye in the round just paired unpairs it, in one step', (
    tester,
  ) async {
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    finish(c);
    planRounds(c, 1);
    await mountWorkspace(tester, c);
    await page(tester, 'Players');
    // Every round is played: the menu still leads to the answer.
    await rightClick(tester, find.text('Given0 Family0'));
    await tester.tap(find.text('Byes…'));
    await tester.pumpAndSettle();
    expect(key('no-byes-left'), findsOneWidget);
    expect(key('unpair-bye-1'), findsNothing);
    planRounds(c, 2);
    await tester.runAsync(() => post(c));
    await tester.pumpAndSettle();
    expect(key('no-byes-left'), findsNothing);
    final steps = c.graph.nodes.length;
    await tester.ensureVisible(key('unpair-bye-1'));
    await tester.pumpAndSettle();
    await tester.tap(key('unpair-bye-1'));
    await tester.pumpAndSettle();
    expect(open(c).rounds, hasLength(1));
    expect(c.event!.player('p0').byes, {2: 1});
    expect(c.graph.nodes.length, steps + 1);
    expect(find.textContaining('create pairings again'), findsOneWidget);
    await tester.tap(key('undo-notice-undo'));
    await tester.pumpAndSettle();
    expect(open(c).rounds, hasLength(2));
    expect(c.event!.player('p0').byes, isEmpty);
    expect(open(c).rounds.last.games.length, 3);
    // Paired again, the round leaves them out with half a point.
    c.unpairForBye('p0', 1);
    await tester.runAsync(() => post(c));
    final bye = open(c).rounds.last.byes.firstWhere((b) => b.player == 'p0');
    expect((bye.points, bye.allocated), (1, false));
    // Once it has started, nothing takes it back.
    c.recordResult(open(c).rounds.last.games.first.id, Outcome.draw);
    expect(() => c.unpairForBye('p1', 1), throwsA(isA<TournamentException>()));
    expect(open(c).rounds, hasLength(2));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a player reinstated is told when they play, and can be put in '
      'the round not started', (tester) async {
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    finish(c);
    c.setWithdrawn(['p5'], true);
    await tester.runAsync(() => post(c));
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    final row = key('bye-p5');
    expect(row, findsOneWidget);
    await rightClick(tester, row);
    expect(find.text('Unpair round 2 and reinstate'), findsOneWidget);
    await tester.tap(find.text('Reinstate from round 3'));
    await tester.pumpAndSettle();
    expect(find.textContaining('They play from round 3.'), findsOneWidget);
    expect(open(c).rounds, hasLength(2));
    // The round missed is on the card, theirs to be made a half-point bye.
    await tester.tap(key('bye-player-p5'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('missed-bye-grid'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: key('missed-bye-grid'), matching: key('bye-2-1')),
    );
    await tester.pumpAndSettle();
    expect(
      open(c).rounds.last.byes.firstWhere((b) => b.player == 'p5').points,
      1,
    );
    c.undo();
    c.undo();
    await tester.pumpAndSettle();
    expect(c.event!.player('p5').withdrawn, isTrue);
    final steps = c.graph.nodes.length;
    await rightClick(tester, row);
    // The card, still open, offers the same.
    await tester.tap(find.text('Unpair round 2 and reinstate').last);
    await tester.pumpAndSettle();
    expect(c.graph.nodes.length, steps + 1);
    expect(open(c).rounds, hasLength(1));
    expect(c.event!.player('p5').withdrawn, isFalse);
    await tester.runAsync(() => post(c));
    expect(
      open(c).rounds.last.games.expand((g) => [g.white, g.black]),
      contains('p5'),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a search leads to a player in another section', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [first, second] = c.event!.sections;
    final other = c.event!.player(second.players.first);
    await mountWorkspace(tester, c);
    await page(tester, 'Players');
    await pickTab(tester, first.id);
    await tester.enterText(key('player-search'), other.name);
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsNothing);
    await tester.tap(find.text('${other.name} is in ${second.name}'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: key('player-search'),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      other.name,
    );
    expect(find.byKey(ValueKey(('player-row', other.id))), findsOneWidget);
    expect(
      find.byKey(ValueKey(('player-row', second.players[1]))),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the menu for selected text goes with Esc, a click or another '
      'page, and still copies', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    final legend = find.textContaining('D draw').last;
    final menu = find.text('Select all');
    // Its panel stays open on the Esc that closes the menu.
    await tester.tap(key('help'));
    await tester.pumpAndSettle();
    Future<void> openMenu() async {
      await rightClick(tester, legend);
      expect(menu, findsOneWidget);
    }

    await openMenu();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(find.byTooltip('Close (Esc)'), findsOneWidget);
    await openMenu();
    await page(tester, 'Players');
    expect(menu, findsNothing);
    await page(tester, 'Pairings');
    await openMenu();
    await chord(tester, LogicalKeyboardKey.digit2);
    expect(menu, findsNothing);
    // Text dragged over is still copied from the menu.
    final from = tester.getTopLeft(legend) + const Offset(1, 6);
    final drag = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    await drag.moveTo(from + const Offset(80, 0));
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tapAt(
      from + const Offset(30, 0),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, isNotEmpty);
    expect(menu, findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a bye row has the boards\' own right-click menu', (
    tester,
  ) async {
    final c = swiss(count: 5);
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    await rightClick(tester, find.text('Bye').last);
    expect(find.text('Select all'), findsNothing);
    expect(find.text('Byes…'), findsOneWidget);
    expect(find.text('Move…'), findsOneWidget);
    expect(find.textContaining('Withdraw'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Byes…'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the corrected score is on screen above the rounds pinned '
      'below', (tester) async {
    final c = swiss(count: 4);
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    finish(c);
    await tester.runAsync(() => post(c));
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await page(tester, 'Pairings');
    openResultCorrection(
      tester.element(find.byType(ResultsView)),
      c,
      c.event!.games.first.id,
    );
    await tester.pumpAndSettle();
    final box = key('correction-score-change');
    final choices = tester.getRect(key('correction-draw'));
    expect(box.hitTestable(), findsOneWidget);
    expect(find.descendant(of: box, matching: find.text('1 → ')), findsNothing);
    await tester.tap(key('correction-draw'));
    await tester.pumpAndSettle();
    expect(box.hitTestable(), findsOneWidget);
    expect(find.descendant(of: box, matching: find.text('1 → ')), findsOne);
    expect(find.descendant(of: box, matching: find.text('0 → ')), findsOne);
    expect(
      find.descendant(of: box, matching: find.text('0.5')),
      findsNWidgets(2),
    );
    expect(tester.getRect(key('correction-draw')), choices);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('withdrawing a player from a finished board says so, with '
      'Undo', (tester) async {
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    finish(c);
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    final g = open(c).rounds.single.games.first;
    final name = c.event!.player(g.white).name;
    await rightClick(tester, key('round-player-${g.id}-${g.white}'));
    await tester.tap(find.text('Withdraw after round 1'));
    await tester.pumpAndSettle();
    expect(c.event!.player(g.white).withdrawn, isTrue);
    expect(find.text('Withdrew $name.'), findsOneWidget);
    await tester.tap(key('undo-notice-undo'));
    await tester.pumpAndSettle();
    expect(c.event!.player(g.white).withdrawn, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a no-show is offered Withdraw only while a round is still to '
      'be paired', (tester) async {
    final c = swiss();
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    final g = open(c).rounds.single.games.first;
    c.recordResult(g.id, Outcome.whiteForfeit);
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    final link = key('withdraw-${g.id}-${g.black}');
    expect(link, findsOneWidget);
    planRounds(c, 1);
    await tester.pumpAndSettle();
    expect(link, findsNothing);
    planRounds(c, 2);
    await tester.pumpAndSettle();
    expect(link, findsOneWidget);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(
      find.text('Withdrew ${c.event!.player(g.black).name}.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Re-pair unstarted boards opens at the top with the cursor in '
      'Reason, and pairs a late entry with the bye', (tester) async {
    final c = swiss(count: 29);
    addTearDown(c.dispose);
    await tester.runAsync(() => post(c));
    c.recordResult(open(c).rounds.single.games.first.id, Outcome.draw);
    final odd = open(c).rounds.single.byes.single.player;
    final late = enterLate(c, rating: 1700);
    c.savePlayer(Player(id: 'asked', name: 'Asked, Abby', byes: const {1: 1}));
    c.movePlayers(['asked'], open(c).id);
    final games = open(c).rounds.single.games;
    await mountWorkspace(tester, c);
    await page(tester, 'Pairings');
    await tester.tap(key('change-pairings'));
    await tester.pumpAndSettle();
    await tester.tap(key('repair-unstarted'));
    await tester.pumpAndSettle();
    // All, None and the first lines of the list are in sight.
    for (final name in [
      'repair-summary',
      'repair-all',
      'repair-none',
      'repair-late-$late',
      'repair-board-2',
    ]) {
      expect(key(name).hitTestable(), findsOneWidget, reason: name);
    }
    final reason = key('repair-reason');
    final field = tester.widget<EditableText>(
      find.descendant(of: reason, matching: find.byType(EditableText)),
    );
    expect(field.focusNode.hasFocus, isTrue);
    expect(
      tester.getRect(reason).bottom,
      lessThan(tester.getRect(key('apply-repair')).top),
    );
    bool ticked(String id) =>
        tester.widget<PlainCheckbox>(key('repair-late-$id')).value!;
    expect(find.text('Late: Late, Larry'), findsOneWidget);
    expect(ticked(late), isTrue);
    // They had asked to sit this round out.
    expect(ticked('asked'), isFalse);
    // No board is to change: only the late entry and the bye.
    await tester.tap(key('repair-none'));
    await tester.pump();
    expect(ticked(late), isFalse);
    await tester.tap(key('repair-late-$late'));
    await tester.pump();
    final still = tester.getRect(reason);
    await tester.enterText(reason, 'Late entry');
    await tester.pump();
    expect(tester.getRect(reason), still, reason: 'typing moves nothing');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final r = open(c).rounds.single;
    expect(
      r.games.take(14).map((g) => g.toJson()),
      games.map((g) => g.toJson()),
    );
    expect({r.games.last.white, r.games.last.black}, {late, odd});
    expect(r.byes.map((b) => b.player), ['asked']);
    expect(find.text('Late, Larry is on board 15.'), findsOneWidget);
    await tester.tap(key('repair-undo'));
    await tester.pumpAndSettle();
    expect(open(c).rounds.single.games, hasLength(14));
    expect(c.event!.player(late).byes, {1: 1});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a late entry that moves a paired section says where it is '
      'now', (tester) async {
    final c = swiss(count: 9);
    addTearDown(c.dispose);
    final all = open(c);
    c.change(
      'Two sections',
      c.event!.copy(
        sections: [
          all.copy(players: all.players.take(5).toList()),
          Section(
            id: 'reserve',
            name: 'Reserve',
            players: all.players.skip(5).toList(),
            plannedRounds: 3,
            boardStart: 3,
          ),
        ],
      ),
    );
    await tester.runAsync(() => post(c));
    await mountWorkspace(tester, c);
    await page(tester, 'Players');
    await pickTab(tester, all.id);
    await tester.tap(find.text('Add player').first);
    await tester.pumpAndSettle();
    await tester.enterText(key('panel-name'), 'Late, Larry');
    final add = find.widgetWithText(FilledButton, 'Add');
    await tester.tap(add);
    await tester.pumpAndSettle();
    // In the window's notice: the form's own line can be below the fold.
    expect(
      find.descendant(
        of: key('undo-notice'),
        matching: find.text('Open is now on boards 5 to 7.'),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
