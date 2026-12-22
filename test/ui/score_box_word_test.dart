import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'workspace_host.dart';

void main() {
  testWidgets('marking a game playing or disputed keeps its word whole and '
      'moves no board', (tester) async {
    final c = fixture(count: 8, format: Format.swiss);
    addTearDown(c.dispose);
    c.post((await tester.runAsync(() => c.propose()))!);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    List<Rect> boards() => [
      for (final g in c.event!.sections.first.rounds.last.games)
        tester.getRect(find.byKey(ValueKey('score-${g.id}-w'))),
    ];
    final before = boards();
    for (final (key, word) in [
      (LogicalKeyboardKey.keyP, 'playing'),
      (LogicalKeyboardKey.slash, 'disputed'),
    ]) {
      final box = find.byKey(
        ValueKey(
          'score-${c.event!.sections.first.rounds.last.games.first.id}-w',
        ),
      );
      await tester.tap(box);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(
        key,
        character: key == LogicalKeyboardKey.slash ? '?' : 'p',
      );
      await tester.pumpAndSettle();
      final text = find.descendant(of: box, matching: find.text(word));
      final line = tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );
      expect(
        line.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: word.length),
        ),
        hasLength(1),
        reason: word,
      );
      expect(boards(), before, reason: word);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
