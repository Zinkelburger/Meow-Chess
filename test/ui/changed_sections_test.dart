// Moving, splitting and combining sections: what the screen says afterwards
// is true, and what cannot be done is said before anything is typed.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/eligibility.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/reports.dart' show crosstable;
import 'package:meow_chess/ui/players_view.dart';
import 'package:meow_chess/ui/setup_panel.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/ui/workspace_pages.dart' show pairingOffer;

import '../support.dart';
import 'inter.dart';
import 'staged_move_test.dart' show tick;
import 'workspace_host.dart';

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(loadInter);

  Future<void> open(WidgetTester tester, TournamentController c) =>
      mountWorkspace(tester, c, size: const Size(1366, 768));

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> undo(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  /// Pairs and finishes a round in every section, White winning.
  Future<void> playRound(WidgetTester tester, TournamentController c) async {
    c.post((await tester.runAsync(() => c.propose()))!);
    for (final g in c.event!.games.toList()) {
      if (!g.outcome.resolved) c.recordResult(g.id, Outcome.whiteWin);
    }
  }

  String textIn(WidgetTester tester, String key) =>
      tester.widget<TextField>(k(key)).controller!.text;

  FilledButton move(WidgetTester tester) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Move'));

  testWidgets('a cell numbers only an opponent in the same section', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await playRound(tester, c);
    final [a, b] = c.event!.sections;
    final game = a.rounds.single.games.first;
    c.movePlayers([game.black], b.id, reason: 'Asked');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(body: PlayersView(controller: c, standingsOnly: true)),
      ),
    );
    await tester.pumpAndSettle();
    String caption(Game g, String player) =>
        tester.widget<Text>(k('cell-opponent-${g.id}-$player')).data!;
    expect(caption(game, game.white), 'W');
    expect(caption(game, game.black), 'B');
    // The tooltip says who it was.
    expect(
      find.ancestor(
        of: k('cell-opponent-${game.id}-${game.black}'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              w.message!.contains(c.event!.player(game.white).name),
        ),
      ),
      findsOneWidget,
    );
    // Opponents still together keep their numbers.
    final other = a.rounds.single.games.last;
    expect(caption(other, other.white), matches(r'^W\d$'));
    // The printed chart names them.
    expect(
      crosstable(c.event!, wall: true, sectionId: b.id),
      contains('L ${c.event!.player(game.white).name} b'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new section takes its rating cap from its name, until the '
      'director says otherwise', (tester) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    await open(tester, c);
    await press(tester, k('new-section'));
    await tester.enterText(k('new-section-name'), 'U1400');
    await tester.pumpAndSettle();
    // Seen with the group closed, and in its field.
    expect(find.textContaining('Rated under 1400'), findsOneWidget);
    await press(tester, k('section-group-players'));
    await tester.ensureVisible(k('new-section-ratingCeiling'));
    expect(textIn(tester, 'new-section-ratingCeiling'), '1400');
    await tester.enterText(k('new-section-name'), 'U1500');
    await tester.pumpAndSettle();
    expect(textIn(tester, 'new-section-ratingCeiling'), '1500');
    // Quads have names of their own.
    await press(tester, find.text('Quads'));
    expect(find.textContaining('Rated under'), findsNothing);
    await press(tester, find.text('Swiss'));
    expect(textIn(tester, 'new-section-ratingCeiling'), '1500');
    // Cleared, it stays clear.
    await tester.enterText(k('new-section-ratingCeiling'), '');
    await tester.pumpAndSettle();
    await tester.enterText(k('new-section-name'), 'U1500 B');
    await tester.enterText(k('new-section-rounds'), '3');
    await tester.pumpAndSettle();
    expect(textIn(tester, 'new-section-ratingCeiling'), '');
    // A cap already typed is never replaced.
    await tester.enterText(k('new-section-ratingCeiling'), '1450');
    await tester.enterText(k('new-section-name'), 'U1200');
    await tester.pumpAndSettle();
    expect(textIn(tester, 'new-section-ratingCeiling'), '1450');
    await tester.enterText(k('new-section-ratingCeiling'), '1200');
    await press(tester, k('create-section'));
    expect(c.event!.sections.last.ratingCeiling, 1200);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sections that played different rounds: Move is grey with the '
      'reason and nothing to type', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await playRound(tester, c);
    c.createSections(const [], format: Format.swiss, name: 'Lower');
    final a = c.event!.sections.first, lower = c.event!.sections.last;
    await open(tester, c);
    await tick(tester, a.players.last);
    await tester.pumpAndSettle();
    await press(tester, k('move-to-${lower.id}'));
    expect(
      tester.widget<Text>(k('move-blocked')).data,
      'These sections have played different numbers of rounds '
      '(${a.name} 1, Lower 0), so players cannot move between them.',
    );
    expect(move(tester).enabled, isFalse);
    expect(k('move-reason'), findsNothing);
    // New section says it beside its grey button, in view.
    await press(tester, find.text('Cancel'));
    await press(tester, k('selection-new-section'));
    expect(
      find
          .text(
            'None of the ticked players can go in: their sections have started',
          )
          .hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Move puts the cursor in the reason, needs none, and is one '
      'Undo', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await playRound(tester, c);
    final [a, b] = c.event!.sections;
    final mover = a.players.last, before = c.event!.encode();
    await open(tester, c);
    await tester.tap(k('player-$mover'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await press(tester, find.text('Move…').last);
    await chooseOption(tester, find.text('Move to').last, b.name);
    tester.testTextInput.enterText('Asked');
    await tester.pumpAndSettle();
    expect(textIn(tester, 'move-reason'), 'Asked');
    expect(find.text('Reason (optional)'), findsOneWidget);
    await tester.enterText(k('move-reason'), '');
    await press(tester, k('apply-player-operation'));
    expect(c.event!.sectionOf(mover)!.id, b.id);
    expect(c.event!.transitions.last['reason'], 'Moved between sections');
    c.undo();
    await tester.pumpAndSettle();
    expect(c.event!.sectionOf(mover)!.id, a.id);
    expect(
      c.event!.sections.map((s) => s.toJson().toString()),
      Event.decode(before).sections.map((s) => s.toJson().toString()),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ticked players move without a reason, and Undo closes what '
      'confirmed it', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await playRound(tester, c);
    final [a, b] = c.event!.sections;
    final mover = a.players.last;
    await open(tester, c);
    await tick(tester, mover);
    await tester.pumpAndSettle();
    await press(tester, k('move-to-${b.id}'));
    tester.testTextInput.enterText('');
    await press(tester, find.widgetWithText(FilledButton, 'Move'));
    expect(c.event!.sectionOf(mover)!.id, b.id);
    expect(k('done-panel'), findsOneWidget);
    await undo(tester);
    expect(c.event!.sectionOf(mover)!.id, a.id);
    expect(k('done-panel'), findsNothing);
    expect(
      find.textContaining(
        'Undid: Moved ${c.event!.player(mover).name} from '
        '${a.name} to ${b.name}',
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a section everyone left is no longer a step in the ratings, '
      'in Combine before and in Set up after', (tester) async {
    final c = fixture(count: 12, format: Format.swiss);
    addTearDown(c.dispose);
    // 2000 to 1850, 1800 to 1650 and 1600 to 1450.
    final [top, mid, low] = c.event!.sections;
    c.change(
      'Rule',
      c.event!.copy(
        timeControl: 'G/60 d5',
        playUpLimit: 100,
        sections: [
          top.copy(name: 'Open'),
          mid.copy(name: 'U1850', ratingCeiling: 1850),
          low.copy(name: 'U1650', ratingCeiling: 1650),
        ],
      ),
    );
    await playRound(tester, c);
    await open(tester, c);
    await tabMenu(tester, low.id, 'Combine sections…');
    await press(tester, k('combine-pick-${mid.id}'));
    await press(tester, k('combine-into-${mid.id}'));
    // 1500 and 1450 are below 1550, which only U1650 itself asked for.
    expect(find.textContaining('are rated outside'), findsNothing);
    await press(tester, k('combine-confirm'));
    expect(c.event!.sections, hasLength(3));
    expect(eventRangeProblems(c.event!), isEmpty);
    expect(setupSections(c.event!).map((s) => s.name), ['Open', 'U1850']);
    await tester.pumpWidget(const SizedBox());

    // Set up still saves what is left.
    await tester.pumpWidget(
      MaterialApp(
        theme: meowTheme(Brightness.light),
        home: Scaffold(
          body: SetupPanel(controller: c, onClose: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('U1650'), findsNothing);
    await tester.enterText(k('set-up-time-control'), 'G/90 d5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(c.event!.timeControl, 'G/90 d5');
    expect(c.event!.sections, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  test('from three small sections up the caution counts them', () {
    final c = fixture(count: 12, format: Format.swiss);
    addTearDown(c.dispose);
    c.change(
      'Five rounds for four players',
      c.event!.copy(
        sections: [for (final s in c.event!.sections) s.copy(plannedRounds: 5)],
      ),
    );
    final caution = pairingOffer(c.event!, c.event!, null).state!.caution!;
    expect(caution.text, '3 sections have too few players.');
    // Combine still opens with all of them ticked.
    expect(caution.sections, hasLength(3));
  });
}
