import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/result_correction_panel.dart';
import 'package:meow_chess/ui/results_view.dart';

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

  testWidgets('what happens to later rounds shows without scrolling in a '
      '1366x768 window', (tester) async {
    final save = find.byKey(const ValueKey('apply-correction'));
    bool canSave() => tester.widget<FilledButton>(save).onPressed != null;
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    for (var round = 1; round <= 2; round++) {
      c.post((await tester.runAsync(() => c.propose()))!);
      if (round == 1) {
        for (final g in c.event!.games) {
          c.recordResult(g.id, Outcome.whiteWin);
        }
      }
    }
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    openResultCorrection(
      tester.element(find.byType(ResultsView)),
      c,
      c.event!.games.first.id,
      outcome: Outcome.draw,
    );
    await tester.pumpAndSettle();
    final keep = find.byKey(const ValueKey('keep-pairings'));
    final unpair = find.byKey(const ValueKey('reopen-round-2'));
    // So are the three results, above.
    for (final f in [
      keep,
      unpair,
      save,
      for (final o in ['whiteWin', 'draw', 'blackWin'])
        find.byKey(ValueKey('correction-$o')),
    ]) {
      expect(
        f.hitTestable(),
        findsOneWidget,
        reason: '$f at ${tester.getRect(f)}',
      );
    }
    // Choosing does not move the choices from under the pointer.
    final at = tester.getRect(unpair);
    await tester.tap(unpair);
    await tester.pumpAndSettle();
    expect(tester.getRect(unpair), at);
    expect(canSave(), isFalse);
    await tester.tap(find.byKey(const ValueKey('confirm-unstarted')));
    await tester.pumpAndSettle();
    expect(tester.getRect(unpair), at);
    expect(canSave(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
