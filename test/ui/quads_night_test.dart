// A quads night at the desk: what the tabs count, where the round buttons
// leave the cursor, and what stays put on Export.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/select.dart';

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

const one = LogicalKeyboardKey.digit1;
Finder k(String key) => find.byKey(ValueKey(key));
Finder round(String label) =>
    find.descendant(of: k('round-selector'), matching: find.text(label));

/// The round buttons that are lit.
List<String> lit(WidgetTester tester) => [
  for (final chip in tester.widgetList<ChoiceChip>(
    find.descendant(of: k('round-selector'), matching: find.byType(ChoiceChip)),
  ))
    if (chip.selected) (chip.label as Text).data!,
];

Future<void> pairings(WidgetTester tester, TournamentController c) async {
  await mountWorkspace(tester, c);
  await tester.tap(find.text('Pairings').first);
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Picks the option starting with [option] from the list labelled [label].
Future<void> choose(WidgetTester tester, String label, String option) async {
  await tap(
    tester,
    find.byWidgetPredicate((w) => w is PlainSelect && w.label == label),
  );
  await tap(
    tester,
    find.descendant(
      of: find.byType(MenuItemButton),
      matching: find.textContaining(option),
    ),
  );
}

int typed(TournamentController c, int round) => [
  for (final s in c.event!.sections)
    for (final r in s.rounds)
      if (r.number == round)
        for (final g in r.games)
          if (g.outcome.resolved) g,
].length;

/// The two lines of a section's tab (`all` for All sections).
bool tabSays(String id, String line) => find
    .descendant(of: k('section-chip-$id'), matching: find.text(line))
    .evaluate()
    .isNotEmpty;

void main() {
  setUpAll(loadInter);

  testWidgets('results go straight into a quad a latecomer completed', (
    tester,
  ) async {
    final c = fixture(count: 7);
    addTearDown(c.dispose);
    c.importPlayers([Player(id: 'late', name: 'Late Comer', rating: 1500)]);
    c.movePlayers(['late'], c.event!.sections.last.id);
    c.createSections([
      for (final p in c.event!.players) p.id,
    ], format: Format.quad);
    await pairings(tester, c);
    for (var n = 1; n <= 4; n++) {
      await press(tester, one);
      expect(find.textContaining('Correct board'), findsNothing);
      expect(typed(c, 1), n);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a round button leaves the cursor on that round\'s first open '
      'board', (tester) async {
    final c = fixture(count: 16);
    addTearDown(c.dispose);
    await pairings(tester, c);
    // The cursor starts in a score box.
    await press(tester, one);
    expect(typed(c, 1), 1);
    await tap(tester, round('1'));
    await press(tester, one);
    expect(typed(c, 1), 2);
    for (final n in [2, 3, 1, 3, 2]) {
      final before = typed(c, n);
      await tap(tester, round('$n'));
      await press(tester, one);
      expect(typed(c, n), before + 1, reason: 'round $n');
    }
    // And after a withdrawal.
    c.setWithdrawn([c.event!.sections.last.players.first], true);
    await tester.pumpAndSettle();
    for (final n in [1, 2]) {
      final before = typed(c, n);
      await tap(tester, round('$n'));
      await press(tester, one);
      expect(typed(c, n), before + 1, reason: 'round $n');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a swap made from Pairings gives the cursor back', (
    tester,
  ) async {
    final c = fixture();
    addTearDown(c.dispose);
    await pairings(tester, c);
    final [first, second] = c.event!.sections;
    await tap(tester, round('1'));
    await tester.tap(
      find.text('Player 00', findRichText: true).first,
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Move…'));
    await choose(tester, 'Move to', second.name);
    await choose(tester, 'Swap with', 'Player 04');
    await tap(tester, k('apply-player-operation'));
    expect(c.event!.sectionOf('p0')!.id, second.id);
    expect(c.event!.sectionOf('p4')!.id, first.id);
    final focus = '${FocusManager.instance.primaryFocus}';
    await press(tester, one);
    expect(typed(c, 1), 1, reason: 'the cursor was on $focus');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quads beside a Swiss: no round button is lit until one is '
      'chosen', (tester) async {
    final c = fixture(count: 11);
    addTearDown(c.dispose);
    c.post(
      (await tester.runAsync(
        () => c.propose(sectionId: c.event!.sections.last.id),
      ))!,
    );
    await pairings(tester, c);
    expect(find.textContaining('Rounds 1–3', findRichText: true), findsOne);
    expect(lit(tester), isEmpty);
    final where = [
      for (final n in ['1', '2', '3', 'All']) tester.getRect(round(n)),
    ];
    for (final n in ['3', '1', 'All']) {
      await tap(tester, round(n));
      expect(lit(tester), [n]);
      expect([
        for (final n in ['1', '2', '3', 'All']) tester.getRect(round(n)),
      ], where);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the tabs count a quad\'s whole schedule, and stay put', (
    tester,
  ) async {
    final c = fixture(count: 16);
    addTearDown(c.dispose);
    await pairings(tester, c);
    final ids = [for (final s in c.event!.sections) s.id];
    List<Rect> tabs() => [
      for (final id in ['all', ...ids]) tester.getRect(k('section-chip-$id')),
    ];
    final where = tabs();
    expect(tabSays('all', '16 players'), isTrue);
    // Round 3 first: the rounds before it are still to come in.
    final [first, ...] = c.pairingEvent.sections;
    c.recordResult(first.rounds.last.games.first.id, Outcome.draw);
    await tester.pumpAndSettle();
    expect(tabSays(first.id, '1 of 6 in'), isTrue);
    expect(tabSays('all', '1 of 24 in'), isTrue);
    expect(tabSays(ids[1], '4 players'), isTrue);
    expect(tabs(), where);
    for (final s in c.pairingEvent.sections) {
      for (final g in s.rounds.expand((r) => r.games).toList()) {
        if (!g.outcome.resolved) c.recordResult(g.id, Outcome.whiteWin);
      }
      await tester.pumpAndSettle();
      expect(tabSays(s.id, 'All results in'), isTrue);
      expect(tabSays('all', 'All results in'), s.id == ids.last);
      expect(tabs(), where);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the first prize moves nothing on Export but what it adds', (
    tester,
  ) async {
    final c = fixture();
    addTearDown(c.dispose);
    for (final s in c.pairingEvent.sections) {
      c.recordResult(s.rounds.first.games.first.id, Outcome.whiteWin);
    }
    await mountWorkspace(tester, c);
    await tap(tester, find.text('Export').first);
    final parts = [
      'jump-us-chess',
      'jump-awards',
      'rating-report',
      'report-details',
      'rating-summary',
      'awards',
      'awards-state',
    ];
    List<Offset> places() => [
      for (final part in parts) tester.getTopLeft(k(part)),
    ];
    final before = places();
    expect(before[0].dx, lessThan(before[1].dx));
    c.change(
      'Add a prize',
      c.event!.copy(
        sections: [
          for (final (i, s) in c.event!.sections.indexed)
            i > 0
                ? s
                : s.copy(
                    prizes: PrizeTable.fromJson({
                      'list': [
                        {'id': 'a', 'kind': 'place', 'place': 1, 'cents': 5000},
                      ],
                    }),
                  ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(k('print-prizes'), findsOne);
    expect(places(), before);
    await tester.pumpWidget(const SizedBox());
  });
}
