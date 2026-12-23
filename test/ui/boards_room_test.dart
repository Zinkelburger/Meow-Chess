// How much of a laptop window the Pairings page leaves for the boards.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'workspace_host.dart';

void main() {
  // The app's own font: the test font is twice as wide, and what fits is
  // the question here.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  testWidgets('at 1440 wide the boards start right under one line of tools', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    final s = c.event!.sections.first;
    for (final g in s.rounds.last.games) {
      c.recordResult(g.id, Outcome.draw);
    }
    c.post((await tester.runAsync(() => c.propose(sectionId: s.id)))!);
    await mountWorkspace(tester, c, size: const Size(1440, 900));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await pickTab(tester, s.id);
    Rect at(String key) => tester.getRect(find.byKey(ValueKey(key)));
    expect(at('print-round').center.dy, at('board-search').center.dy);
    expect(
      at('board-column-header').top - at('round-selector').bottom,
      lessThan(64),
    );
    // An earlier round is said to be read-only under its boards, and
    // picking it moves neither the tools nor the boards.
    final header = at('board-column-header');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('round-selector')),
        matching: find.text('1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(at('board-column-header'), header);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('result-legend')),
        matching: find.byKey(const ValueKey('past-round-banner')),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
