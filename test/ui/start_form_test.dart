import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/main.dart';

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('meow_chess/file_open');
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-start-');
    final recent = [
      for (var i = 0; i < 6; i++) '${directory.path}/Saturday $i.meow',
    ];
    for (final path in recent) {
      fixture(count: 8, path: path).dispose();
    }
    File(
      '${directory.path}/library.json',
    ).writeAsStringSync(jsonEncode(recent));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'ready' ? <String>[] : null,
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MeowApp(
        dataDirectory: directory,
        defaultTournamentsFolder: '${directory.path}/Meow-Chess',
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A real mouse click: the page's text selection sees it too.
  Future<void> click(WidgetTester tester, Finder target) =>
      tester.tap(target, kind: PointerDeviceKind.mouse);

  /// Where everything that is not the form stands.
  Map<String, Rect> places(WidgetTester tester) => {
    'title': tester.getRect(find.text('Meow Chess')),
    'theme': tester.getRect(find.byTooltip('Dark mode')),
    'heading': tester.getRect(find.text('Recent events')),
    'first event': tester.getRect(find.widgetWithText(ListTile, 'Saturday 0')),
  };

  final name = find.byKey(const ValueKey('new-event-name'));
  EditableText field(WidgetTester tester) => tester.widget<EditableText>(
    find.descendant(of: name, matching: find.byType(EditableText)),
  );

  for (final (label, button) in [
    ('New tournament', find.text('New tournament')),
    ('Duplicate event', find.byKey(const ValueKey('new-event-like'))),
    ('a row\'s Duplicate', find.byTooltip('Duplicate event').first),
  ]) {
    testWidgets('$label puts the cursor in Event name and moves nothing', (
      tester,
    ) async {
      await start(tester);
      final before = places(tester);
      await click(tester, button);
      await tester.pump();
      await tester.pump();
      expect(places(tester), before);
      expect(field(tester).focusNode.hasFocus, isTrue);
      // Typing at once goes into the field, and still moves nothing.
      tester.testTextInput.enterText('Friday Blitz');
      await tester.pumpAndSettle();
      expect(field(tester).controller.text, 'Friday Blitz');
      expect(places(tester), before);
      // Esc brings the buttons back.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(name, findsNothing);
      expect(places(tester), before);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('opening the form and typing rebuild only the form', (
    tester,
  ) async {
    await start(tester);
    var built = 0;
    debugOnRebuildDirtyWidget = (element, _) => built++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final watch = Stopwatch()..start();
    await click(tester, find.text('New tournament'));
    await tester.pump();
    final opening = (built, watch.elapsedMilliseconds);
    await tester.pumpAndSettle();
    await tester.showKeyboard(name);
    await tester.pumpAndSettle();
    built = 0;
    watch.reset();
    tester.testTextInput.enterText('F');
    await tester.pump();
    final typing = (built, watch.elapsedMilliseconds);
    debugOnRebuildDirtyWidget = null;
    debugPrint('REBUILT opening $opening, one key $typing (widgets, ms)');
    expect(opening.$1, lessThan(500));
    expect(typing.$1, lessThan(200));
    await tester.pumpWidget(const SizedBox());
  });
}
