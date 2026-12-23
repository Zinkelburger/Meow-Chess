// Edit pairings: nothing moves under the pointer, a swap that makes a poor
// pairing says so without stopping it, and Undo works throughout.
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

import '../support.dart';
import 'inter.dart';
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

/// The score-group headings on screen, top to bottom, with where each is.
List<(String, double)> groups(WidgetTester tester) => [
  for (final e in find.textContaining(RegExp(r'^[\d½]+ points?$')).evaluate())
    ((e.widget as Text).data!, tester.getTopLeft(find.byWidget(e.widget)).dy),
];

/// [count] players in one Swiss with [rounds] rounds paired and every round
/// but the last played, White winning.
Future<TournamentController> swissRound(
  WidgetTester tester,
  int count, {
  required int rounds,
}) async {
  final c = TournamentController(SqliteEventRepository(':memory:'));
  addTearDown(c.dispose);
  c.create('Club Open');
  c.importPlayers([
    for (var i = 0; i < count; i++)
      Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 50),
  ]);
  c.addSection('Open', Format.swiss, 4);
  for (var n = 1; n <= rounds; n++) {
    c.post((await tester.runAsync(() => c.propose()))!);
    if (n == rounds) break;
    for (final g in last(c).games) {
      c.recordResult(g.id, Outcome.whiteWin);
    }
  }
  return c;
}

/// Four players with round 1 played and round 2 up.
Future<TournamentController> secondRound(WidgetTester tester) async {
  final c = fixture(count: 4, format: Format.swiss);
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

  testWidgets('with results in, only the boards still waiting are edited', (
    tester,
  ) async {
    final c = await swissRound(tester, 9, rounds: 2);
    final [done, a, b, _] = last(c).games;
    c.recordResult(done.id, Outcome.whiteWin);
    await mountWorkspace(tester, c, size: const Size(1440, 900));
    await openPairings(tester, c);
    final before = boards(tester, c);
    final headings = groups(tester);
    await editPairings(tester);
    expect(boards(tester, c), before, reason: 'editing');
    // A name on the finished board is not one to pick.
    await tester.tap(playerOn(c, done.white));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.textContaining('Swap Player'), findsNothing);

    // Players from different score groups change places: names move, and
    // neither the boards nor the headings over them do.
    await swap(tester, c, a.white, b.white);
    expect(last(c).games[1].white, b.white);
    expect(last(c).games.first.outcome, Outcome.whiteWin);
    expect(boards(tester, c), before, reason: 'swapped');
    expect(groups(tester), headings);

    // A result arriving on the picked player's board drops the pick.
    await tester.tap(playerOn(c, b.white));
    await tester.pumpAndSettle();
    expect(find.textContaining('Swap Player'), findsOneWidget);
    c.recordResult(last(c).games[1].id, Outcome.draw);
    await tester.pumpAndSettle();
    expect(find.textContaining('Swap Player'), findsNothing);
    expect(find.byKey(const ValueKey('swap-banner')), findsOneWidget);
    // The last result ends the editing.
    for (final g in last(c).games.skip(2)) {
      c.recordResult(g.id, Outcome.draw);
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('swap-banner')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the bye is swapped like a board, and moves nothing', (
    tester,
  ) async {
    final c = await swissRound(tester, 5, rounds: 1);
    final had = last(c).byes.single.player;
    final seated = last(c).games.first.white;
    await mountWorkspace(tester, c, size: const Size(1440, 900));
    await openPairings(tester, c);
    final row = tester.getRect(find.byKey(ValueKey('bye-$had')));
    await editPairings(tester);
    expect(tester.getRect(find.byKey(ValueKey('bye-$had'))), row);
    await tester.tap(find.byKey(ValueKey('swap-bye-$had')));
    await tester.pumpAndSettle();
    await tester.tap(playerOn(c, seated));
    await tester.pumpAndSettle();
    expect(last(c).byes.single.player, seated);
    expect(last(c).games.first.white, had);
    expect(tester.getRect(find.byKey(ValueKey('bye-$seated'))), row);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(last(c).byes.single.player, had);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with every section on screen, the grey Change pairings says '
      'to choose a tab', (tester) async {
    final c = await secondRound(tester);
    final open = c.event!.sections.first;
    c.change(
      'Another section',
      c.event!.copy(
        sections: [
          open,
          Section(
            id: 'other',
            name: 'Other',
            players: const [],
            format: Format.swiss,
            plannedRounds: 4,
          ),
        ],
      ),
    );
    await mountWorkspace(tester, c);
    await openPairings(tester, c);
    const why = 'Choose a section tab to change its pairings';
    expect(find.byTooltip(why), findsNothing);
    await pickTab(tester, 'all');
    final button = find.byKey(const ValueKey('change-pairings'));
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    expect(
      find.ancestor(of: button, matching: find.byTooltip(why)),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a warning about the swaps made is not cut off on a laptop', (
    tester,
  ) async {
    await loadInter();
    final c = await secondRound(tester);
    for (final (i, name) in [
      'Iris Fairbairn',
      'Mina Ironside',
      'Roderic Rushmere',
      'Gideon Garrow',
    ].indexed) {
      c.savePlayer(c.event!.player('p$i').copy(name: name));
    }
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await openPairings(tester, c);
    await editPairings(tester);
    // Everyone back against their round 1 opponent: two warnings.
    final first = meetings(c.event!.sections.first.rounds.first);
    final [a, b] = last(c).games;
    final met = [
      b.white,
      b.black,
    ].firstWhere((id) => first.contains(([a.white, id]..sort()).join('-')));
    await swap(tester, c, a.black, met);
    final text = tester.widget<Text>(warning).data!;
    expect(text, startsWith('2 pairings to check: '));
    // Who meets again can be read; it was cut before that.
    final end = text.indexOf('meet again') + 'meet again'.length;
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.descendant(of: warning, matching: find.byType(RichText)),
          )
          .getBoxesForSelection(
            TextSelection(baseOffset: end - 1, extentOffset: end),
          ),
      isNotEmpty,
      reason: text,
    );
    expect(find.textContaining('Click two players'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
