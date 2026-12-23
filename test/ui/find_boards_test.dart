// Getting to a section and to what is still missing: Ctrl+1–9 choose a
// section tab, and "Round 2 can be paired after 1 more result" leads to the
// board. The crosstable and the player's card say who has met whom.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/section_tabs.dart';

import '../support.dart';
import 'workspace_host.dart';

String? shownSection(WidgetTester tester) =>
    tester.widget<SectionTabs>(find.byType(SectionTabs)).sectionId;

Future<TournamentController> playedRound(WidgetTester tester) async {
  final c = fixture(format: Format.swiss);
  addTearDown(c.dispose);
  c.post((await tester.runAsync(() => c.propose()))!);
  return c;
}

void main() {
  testWidgets('Ctrl and a number choose a section tab', (tester) async {
    final c = await playedRound(tester);
    final [first, second] = c.event!.sections;
    await mountWorkspace(tester, c);
    await chord(tester, LogicalKeyboardKey.digit3);
    expect(shownSection(tester), second.id);
    await chord(tester, LogicalKeyboardKey.digit2);
    expect(shownSection(tester), first.id);
    // No such tab: nothing happens.
    await chord(tester, LogicalKeyboardKey.digit9);
    expect(shownSection(tester), first.id);

    // From a score box it chooses the tab, and enters no result.
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    final g = first.rounds.last.games.first;
    await tester.tap(find.byKey(ValueKey('score-${g.id}-w')));
    await tester.pumpAndSettle();
    await chord(tester, LogicalKeyboardKey.digit1);
    expect(shownSection(tester), isNull);
    expect(
      c.event!.games.every((g) => g.outcome == Outcome.unreported),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what the next round waits for leads to those boards', (
    tester,
  ) async {
    final c = await playedRound(tester);
    final s = c.event!.sections.first;
    final [first, second] = s.rounds.last.games;
    c.recordResult(first.id, Outcome.draw);
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, s.id);
    expect(find.byKey(ValueKey('game-${first.id}')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('show-missing')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('game-${first.id}')), findsNothing);
    expect(find.byKey(ValueKey('game-${second.id}')), findsOneWidget);
    // The cursor is on it: the next key is its result.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(
      c.event!.games.firstWhere((g) => g.id == second.id).outcome,
      Outcome.whiteWin,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('going to the missing boards does not leave the next round '
      'showing only those', (tester) async {
    final c = await playedRound(tester);
    final s = c.event!.sections.first;
    c.recordResult(s.rounds.last.games.first.id, Outcome.draw);
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, s.id);
    bool only() => tester.widget<FilterChip>(find.byType(FilterChip)).selected;
    await tester.tap(find.byKey(const ValueKey('show-missing')));
    await tester.pumpAndSettle();
    expect(only(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    c.post((await tester.runAsync(() => c.propose(sectionId: s.id)))!);
    await tester.pumpAndSettle();
    expect(only(), isFalse);
    final [first, second] = c.event!.sections.first.rounds.last.games;
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    for (final g in [first, second]) {
      expect(find.byKey(ValueKey('game-${g.id}')), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('crosstable cells name the color and opponent at '
        '${scale}x text', (tester) async {
      final c = await playedRound(tester);
      final s = c.event!.sections.first;
      final g = s.rounds.last.games.first;
      await mountWorkspace(
        tester,
        c,
        size: const Size(1800, 1000) * scale,
        scale: scale,
      );
      await tester.tap(find.text('Pairings').first);
      await tester.pumpAndSettle();
      await pickTab(tester, s.id);
      Finder caption(String player) =>
          find.byKey(ValueKey('cell-opponent-${g.id}-$player'));
      String number(String id) => '${s.players.indexOf(id) + 1}';
      expect(tester.widget<Text>(caption(g.white)).data, 'W${number(g.black)}');
      expect(tester.widget<Text>(caption(g.black)).data, 'B${number(g.white)}');
      final row = find.byKey(ValueKey('player-${g.white}'));
      final before = tester.getRect(row);
      if (scale == 1) expect(before.height, 33);
      // Entering the result changes the mark and no height.
      c.recordResult(g.id, Outcome.whiteWin);
      await tester.pumpAndSettle();
      expect(tester.getRect(row).height, before.height);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a double round gives each game its own readable caption', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final id = c.event!.sections.first.id;
    c.change(
      'Two games a round',
      c.event!.copy(
        sections: [
          for (final s in c.event!.sections)
            s.id == id ? s.copy(doubleGames: true) : s,
        ],
      ),
    );
    c.post((await tester.runAsync(() => c.propose(sectionId: id)))!);
    await mountWorkspace(tester, c, size: const Size(1800, 1000));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, id);
    final games = c.event!.sections.first.rounds.last.games;
    final players = c.event!.sections.first.players;
    for (final g in games) {
      final caption = find.byKey(ValueKey('cell-opponent-${g.id}-${g.white}'));
      expect(
        tester.widget<Text>(caption).data,
        '${players.indexOf(g.black) + 1}',
      );
      // Drawn at its own size, not shrunk to the box.
      final shown = tester.getRect(caption).height;
      expect(shown, tester.getSize(caption).height, reason: g.id);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a player\'s card lists their games', (tester) async {
    final c = await playedRound(tester);
    final s = c.event!.sections.first;
    final g = s.rounds.last.games.first;
    c.recordResult(g.id, Outcome.whiteWin);
    await mountWorkspace(tester, c);
    await tester.tap(find.byKey(ValueKey('player-${g.white}')));
    await tester.pumpAndSettle();
    final group = find.byKey(const ValueKey('group-games'));
    await tester.ensureVisible(group);
    expect(
      find.descendant(of: group, matching: find.text('1 point')),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: group, matching: find.text('Games')));
    await tester.pumpAndSettle();
    final other = c.event!.player(g.black);
    final games = find.byKey(const ValueKey('panel-games'));
    for (final text in [
      'R1',
      '1',
      'White',
      '${other.name} (${other.rating})',
    ]) {
      expect(
        find.descendant(of: games, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });
}
