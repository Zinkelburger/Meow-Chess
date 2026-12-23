// Edit pairings: nothing moves under the pointer, a swap that makes a poor
// pairing says so without stopping it, and Undo works throughout.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'workspace_host.dart';

final warning = find.byKey(const ValueKey('swap-warning'));

Round last(TournamentController c) => c.event!.sections.first.rounds.last;

/// Who meets whom, whatever the colors.
Set<String> meetings(Round r) => {
  for (final g in r.games) ([g.white, g.black]..sort()).join('-'),
};

Finder playerOn(TournamentController c, String id) {
  final g = last(c).games.firstWhere((g) => g.white == id || g.black == id);
  return find.byKey(ValueKey('round-player-${g.id}-$id'));
}

Future<void> openPairings(WidgetTester tester, TournamentController c) async {
  await tester.tap(find.text('Pairings').first);
  await tester.pumpAndSettle();
  await pickTab(tester, c.event!.sections.first.id);
}

Future<void> editPairings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('change-pairings')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('edit-pairings')));
  await tester.pumpAndSettle();
}

Future<void> swap(
  WidgetTester tester,
  TournamentController c,
  String a,
  String b,
) async {
  await tester.tap(playerOn(c, a));
  await tester.pumpAndSettle();
  await tester.tap(playerOn(c, b));
  await tester.pumpAndSettle();
}

/// Where each board of the round on screen is.
List<Rect> boards(WidgetTester tester, TournamentController c) => [
  for (final g in last(c).games)
    tester.getRect(find.byKey(ValueKey('score-${g.id}-w'))),
];

/// A few players with round 1 played and round 2 up.
Future<TournamentController> secondRound(
  WidgetTester tester, {
  int count = 4,
}) async {
  final c = fixture(count: count, format: Format.swiss);
  addTearDown(c.dispose);
  c.post((await tester.runAsync(() => c.propose()))!);
  for (final g in last(c).games) {
    c.recordResult(g.id, Outcome.draw);
  }
  c.post((await tester.runAsync(() => c.propose()))!);
  return c;
}

void main() {
  for (final size in [const Size(1366, 768), const Size(1000, 800)]) {
    testWidgets('no board moves from reading to editing to swapping at '
        '${size.width.toInt()} wide', (tester) async {
      final c = await secondRound(tester);
      await mountWorkspace(tester, c, size: size);
      await openPairings(tester, c);
      final before = boards(tester, c);
      await editPairings(tester);
      expect(boards(tester, c), before, reason: 'editing');
      final [a, b] = last(c).games;
      await tester.tap(playerOn(c, a.white));
      await tester.pumpAndSettle();
      expect(boards(tester, c), before, reason: 'one player picked');
      await tester.tap(playerOn(c, b.white));
      await tester.pumpAndSettle();
      expect(last(c).games.first.white, b.white);
      expect(boards(tester, c), before, reason: 'swapped');
      await tester.tap(find.byKey(const ValueKey('done-swapping')));
      await tester.pumpAndSettle();
      expect(boards(tester, c), before, reason: 'done');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no board moves to correct an earlier round at '
        '${size.width.toInt()} wide', (tester) async {
      final c = await secondRound(tester);
      await mountWorkspace(tester, c, size: size);
      await openPairings(tester, c);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('round-selector')),
          matching: find.text('1'),
        ),
      );
      await tester.pumpAndSettle();
      final g = c.event!.sections.first.rounds.first.games.first;
      final box = find.byKey(ValueKey('score-${g.id}-w'));
      final before = tester.getRect(box);
      await tester.tap(find.text('Correct a result'));
      await tester.pumpAndSettle();
      expect(tester.getRect(box), before);
      await tester.tap(find.text('Done correcting'));
      await tester.pumpAndSettle();
      expect(tester.getRect(box), before);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a swap that makes players meet again is made, and said', (
    tester,
  ) async {
    final c = await secondRound(tester);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await openPairings(tester, c);
    await editPairings(tester);
    expect(warning, findsNothing);
    final first = meetings(c.event!.sections.first.rounds.first);
    final [a, b] = last(c).games;
    // a.white met one player of the other board in round 1: bring them back.
    final met = [
      b.white,
      b.black,
    ].firstWhere((id) => first.contains(([a.white, id]..sort()).join('-')));
    await swap(tester, c, a.black, met);
    expect(meetings(last(c)), first, reason: 'the swap was made');
    expect(warning, findsOneWidget);
    // Undo works from here and takes the warning with it.
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(meetings(last(c)).intersection(first), isEmpty);
    expect(warning, findsNothing);
    expect(find.byKey(const ValueKey('swap-banner')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a swap against a do-not-pair request says why it is refused, '
      'until the next click', (tester) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final [a, b] = last(c).games;
    c.savePlayer(c.event!.player(a.white).copy(avoid: {b.black}));
    final before = meetings(last(c));
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await openPairings(tester, c);
    await editPairings(tester);
    await swap(tester, c, a.black, b.black);
    expect(meetings(last(c)), before);
    expect(warning, findsOneWidget);
    await tester.tap(playerOn(c, a.black));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Undo takes back a swap made with the mouse, from the keyboard', (
    tester,
  ) async {
    final c = await secondRound(tester);
    await mountWorkspace(tester, c);
    await openPairings(tester, c);
    Future<void> click(Finder f) async {
      await tester.tap(f, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    // From a board being scored, whose game the swap replaces.
    await click(find.byKey(ValueKey('score-${last(c).games.first.id}-w')));
    await click(find.byKey(const ValueKey('change-pairings')));
    await click(find.byKey(const ValueKey('edit-pairings')));
    final before = meetings(last(c));
    final [a, b] = last(c).games;
    await click(playerOn(c, a.white));
    await click(playerOn(c, b.white));
    expect(meetings(last(c)), isNot(before));
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(meetings(last(c)), before);
    // Again, now that Undo itself has replaced the games.
    await click(playerOn(c, a.white));
    await click(playerOn(c, b.black));
    expect(meetings(last(c)), isNot(before));
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(meetings(last(c)), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the bye pairing gave changes hands like a board does, and a '
      'second bye is pointed out', (tester) async {
    final c = await secondRound(tester, count: 5);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await openPairings(tester, c);
    await editPairings(tester);
    final had = c.event!.sections.first.rounds.first.byes.single.player;
    final bye = last(c).byes.single;
    expect(bye.player, isNot(had));
    final seat = last(
      c,
    ).games.firstWhere((g) => g.white == had || g.black == had);
    final before = boards(tester, c);
    await tester.tap(find.byKey(ValueKey('bye-player-${bye.player}')));
    await tester.pumpAndSettle();
    expect(boards(tester, c), before, reason: 'the bye picked');
    await tester.tap(playerOn(c, had));
    await tester.pumpAndSettle();
    expect(boards(tester, c), before, reason: 'swapped');
    final now = last(c).byes.single;
    expect((now.player, now.points, now.allocated), (had, bye.points, true));
    final board = last(c).games.firstWhere((g) => g.board == seat.board);
    expect({board.white, board.black}, contains(bye.player));
    expect(warning, findsOneWidget);
    expect(find.textContaining('already had a bye in round 1'), findsOneWidget);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(last(c).byes.single.player, bye.player);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a bye a player asked for stays theirs', (tester) async {
    final c = fixture(count: 5, format: Format.swiss);
    addTearDown(c.dispose);
    final asked = c.event!.sections.first.players.last;
    c.savePlayer(c.event!.player(asked).copy(byes: {1: 1}));
    c.post((await tester.runAsync(() => c.propose()))!);
    expect(last(c).byes.single.allocated, isFalse);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await openPairings(tester, c);
    await editPairings(tester);
    final before = meetings(last(c));
    await tester.tap(find.byKey(ValueKey('bye-player-$asked')));
    await tester.pumpAndSettle();
    await tester.tap(playerOn(c, last(c).games.first.white));
    await tester.pumpAndSettle();
    expect(last(c).byes.single.player, asked);
    expect(meetings(last(c)), before);
    await tester.pumpWidget(const SizedBox());
  });
}
