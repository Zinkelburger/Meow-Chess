// The Pairings page takes back a round nobody has started, and the move
// forms say which pairings go with a move before it is made.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'staged_move_test.dart' show mountPlayers, tick;
import 'workspace_host.dart';

void main() {
  final unpair = find.byKey(const ValueKey('unpair-round'));

  testWidgets('Unpair round takes back a round until a result is in', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final id = c.event!.sections.first.id;
    c.post((await tester.runAsync(() => c.propose(sectionId: id)))!);
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, id);
    Future<void> menu() async {
      await tester.tap(find.byKey(const ValueKey('change-pairings')));
      await tester.pumpAndSettle();
    }

    await menu();
    await tester.tap(unpair);
    await tester.pumpAndSettle();
    expect(c.event!.sections.first.rounds, isEmpty);
    await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
    await tester.pumpAndSettle();
    expect(c.event!.sections.first.rounds, hasLength(1));
    c.recordResult(c.event!.games.first.id, Outcome.whiteWin);
    await tester.pumpAndSettle();
    await menu();
    expect(tester.widget<MenuItemButton>(unpair).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a bulk move says what it unpairs, then does both', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final [from, to] = c.event!.sections;
    final mover = from.players.first;
    await mountPlayers(tester, c);
    await tick(tester, mover);
    await tester.tap(find.byKey(ValueKey('move-to-${to.id}')));
    await tester.pumpAndSettle();
    final note = tester
        .widget<Text>(find.byKey(const ValueKey('move-unpairs')))
        .data!;
    expect(note, allOf(contains(from.name), contains(to.name)));
    await tester.tap(find.widgetWithText(FilledButton, 'Unpair and move'));
    await tester.pumpAndSettle();
    expect(c.event!.sectionOf(mover)!.id, to.id);
    expect(c.event!.sections.expand((s) => s.rounds), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a player with a requested bye who turns up is put in from '
      'their card, until the round starts', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final s = c.event!.sections.first;
    final id = s.players.first, other = s.players.last;
    c.reserveBye(id, 1, 1);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, s.id);
    final play = find.byKey(const ValueKey('unpair-play'));
    Future<void> byes() async {
      await tester.tap(
        find.byKey(ValueKey('bye-$id')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Byes…'));
      await tester.pumpAndSettle();
    }

    await byes();
    expect(
      find.descendant(of: play, matching: find.text('Unpair and play round 1')),
      findsOneWidget,
    );
    // Not the buttons of someone at a board.
    expect(find.byKey(const ValueKey('unpair-bye-1')), findsNothing);
    final steps = c.graph.nodes.length;
    await tester.ensureVisible(play);
    await tester.pumpAndSettle();
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(c.event!.sections.first.rounds, isEmpty);
    expect(c.event!.player(id).byes, isEmpty);
    expect(c.graph.nodes.length, steps + 1);
    expect(find.textContaining('create pairings again'), findsOneWidget);
    expect(play, findsNothing);
    await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
    await tester.pumpAndSettle();
    expect(c.event!.sections.first.rounds, hasLength(1));
    expect(c.event!.player(id).byes, {1: 1});
    // Paired again, they have a board.
    c.unpairToPlay(id);
    c.post((await tester.runAsync(() => c.propose(sectionId: s.id)))!);
    final games = c.event!.sections.first.rounds.last.games;
    expect(games.expand((g) => [g.white, g.black]), contains(id));
    // Someone at a board has nothing to come back from.
    expect(() => c.unpairToPlay(other), throwsA(isA<TournamentException>()));
    await tester.pumpWidget(const SizedBox());
  });
}
