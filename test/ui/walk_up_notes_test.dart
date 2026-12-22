// What adding a player did is said where it was done: no section, a rating
// outside the range, a fifth player in a quad.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/player_actions.dart';
import 'package:meow_chess/ui/player_panel.dart';

import '../support.dart';
import 'create_pairings_scope_test.dart' show press;
import 'late_entry_panel_test.dart' show show;
import 'workspace_host.dart';

void main() {
  final addedNote = find.byKey(const ValueKey('panel-added-note'));
  Finder field(String key) => find.byKey(ValueKey('panel-$key'));

  Future<PlayerPanelState> addForm(
    WidgetTester tester,
    TournamentController c, {
    String? sectionId,
  }) async {
    final key = GlobalKey<PlayerPanelState>();
    await show(
      tester,
      PlayerPanel(
        key: key,
        controller: c,
        sectionId: sectionId,
        onClose: () {},
        memberSearch: (_) async => const [],
      ),
    );
    return key.currentState!;
  }

  Future<void> add(
    WidgetTester tester,
    PlayerPanelState form,
    String name,
    String rating,
  ) async {
    await tester.enterText(field('name'), name);
    await tester.enterText(field('rating'), rating);
    await tester.pump();
    expect(form.commit(), isTrue);
    await tester.pumpAndSettle();
  }

  testWidgets('a walk-up in no section is said to be in none', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final form = await addForm(tester, c);
    await add(tester, form, 'Bertrand Hollis', '1500');
    expect(
      tester.widget<Text>(addedNote).data,
      contains('Bertrand Hollis is in no section'),
    );
  });

  testWidgets('a rating outside the section is said after adding', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final s = c.event!.sections.last;
    c.change(
      'Cap',
      c.event!.copy(
        sections: [c.event!.sections.first, s.copy(ratingCeiling: 1900)],
      ),
    );
    final form = await addForm(tester, c, sectionId: s.id);
    await add(tester, form, 'Too Strong', '1950');
    expect(tester.widget<Text>(addedNote).data, contains('1900'));
    expect(c.event!.sections.last.players, hasLength(5));
    await add(tester, form, 'In Range', '1500');
    expect(addedNote, findsNothing);
  });

  testWidgets('a fifth player in a quad is warned of before and after', (
    tester,
  ) async {
    final c = fixture();
    addTearDown(c.dispose);
    final quad = c.event!.sections.first;
    final form = await addForm(tester, c, sectionId: quad.id);
    expect(find.byKey(const ValueKey('panel-join-fifth')), findsOneWidget);
    await add(tester, form, 'Fifth Player', '1500');
    expect(tester.widget<Text>(addedNote).data, contains('5 players'));
    // One out again puts the quad right, so no exchange is asked for.
    final [five, four] = c.event!.sections;
    expect(swapNeeded(c.event!, five, four), isTrue);
    expect(
      swapNeeded(
        c.event!,
        five,
        four.copy(players: four.players.take(3).toList()),
      ),
      isFalse,
    );
  });

  testWidgets('Create pairings says who is in no section', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    c.savePlayer(Player(id: 'loose', name: 'Bertrand Hollis', rating: 1500));
    await mountWorkspace(tester, c);
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await press(tester, c);
    expect(c.event!.sections.first.rounds, hasLength(1));
    expect(find.textContaining('in no section: Bertrand Hollis'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });
}
