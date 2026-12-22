import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';

import 'workspace_host.dart';

TournamentController _paired() {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create('Club Open');
  c.importPlayers([
    for (final (i, r) in [1900, 1700, 1500, 0].indexed)
      Player(
        id: 'p$i',
        name: 'Player $i',
        rating: r,
        memberId: '${12000000 + i}',
      ),
  ]);
  c.addSection('Open', Format.swiss, 3);
  return c;
}

void main() {
  testWidgets('a wide board sheet gives each player\'s rating', (tester) async {
    final c = _paired();
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1800, 900));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, c.event!.sections.single.id);
    String rating(String id) {
      final g = c.event!.games.firstWhere(
        (g) => g.white == id || g.black == id,
      );
      return tester
          .widget<Text>(find.byKey(ValueKey('board-rating-${g.id}-$id')))
          .data!;
    }

    expect(
      [for (var i = 0; i < 4; i++) rating('p$i')],
      ['1900', '1700', '1500', 'UNR'],
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a narrow one keeps its room for the names', (tester) async {
    final c = _paired();
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(600, 900));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, c.event!.sections.single.id);
    expect(
      find.byKey(ValueKey('round-player-${c.event!.games.first.id}-p0')),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((w) => '${w.key}'.contains('board-rating-')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
