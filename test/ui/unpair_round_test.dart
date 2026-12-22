// The Pairings page takes back a round nobody has started, and the move
// forms say which pairings go with a move before it is made.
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
}
