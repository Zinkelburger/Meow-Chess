// Tab goes through the whole workspace, each control once, wherever the page
// has scrolled to.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/results_view.dart';

import '../support.dart';
import 'workspace_host.dart';

/// The keys of the focused control and what holds it, nearest first.
List<String> keysAt(FocusNode node) {
  final keys = <String>[];
  node.context?.visitAncestorElements((e) {
    if (e.widget.key case final ValueKey<Object?> key) keys.add('${key.value}');
    return true;
  });
  return keys;
}

void main() {
  // Below 1040 the boards and the crosstable share one scroll view.
  for (final width in [1000.0, 1400.0, 1900.0]) {
    for (final back in [false, true]) {
      testWidgets(
        '${back ? 'Shift+Tab' : 'Tab'} from the boards reaches every part of '
        'the page once at ${width.toInt()} wide',
        (tester) async {
          final c = fixture(count: 16, format: Format.swiss);
          addTearDown(c.dispose);
          for (final s in c.event!.sections) {
            c.post((await tester.runAsync(() => c.propose(sectionId: s.id)))!);
          }
          await mountWorkspace(tester, c, size: Size(width, 700));
          await tester.tap(find.text('Pairings').first);
          await tester.pumpAndSettle();
          final row = tester
              .state<ResultsViewState>(find.byType(ResultsView))
              .visibleRows()
              .lastWhere(
                (r) => find
                    .byKey(ValueKey('score-${r.game.id}-w'))
                    .evaluate()
                    .isNotEmpty,
              );
          final box = find.byKey(ValueKey('score-${row.game.id}-w'));
          await tester.ensureVisible(box);
          await tester.pumpAndSettle();
          await tester.tap(box);
          await tester.pumpAndSettle();
          final start = FocusManager.instance.primaryFocus!;
          final seen = <FocusNode>[], keys = <String>{};
          if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          for (var i = 0; i < 80; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final now = FocusManager.instance.primaryFocus!;
            if (now == start) break;
            expect(
              seen,
              isNot(contains(now)),
              reason: 'twice at ${keysAt(now).take(3)}',
            );
            seen.add(now);
            keys.addAll(keysAt(now));
          }
          if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          expect(FocusManager.instance.primaryFocus, start);
          expect(
            keys,
            containsAll([
              'event-details',
              'undo',
              'section-chip-all',
              'section-chip-${c.event!.sections.last.id}',
              'board-search',
              'player-search',
              'status-backup',
            ]),
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
