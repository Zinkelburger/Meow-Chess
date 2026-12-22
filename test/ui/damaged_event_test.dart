import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/main.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const save = MethodChannel('meow_chess/file_save');
  late Directory directory;
  late String eventPath;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-damaged-ui-');
    eventPath = p.join(directory.path, 'event.meow');
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(save, null);
    directory.deleteSync(recursive: true);
  });

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MeowApp(dataDirectory: directory, initialPath: eventPath),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a damaged event is refused on the start screen and recovered there',
    (tester) async {
      fixture(path: eventPath).dispose();
      sqlite3.open(eventPath)
        ..execute('DELETE FROM membership WHERE rowid=1')
        ..close();
      final bytes = File(eventPath).readAsBytesSync();
      await start(tester);
      expect(find.textContaining('is damaged'), findsOneWidget);
      final copy = p.join(directory.path, 'event-recovered.meow');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        save,
        (_) async => copy,
      );
      await tester.tap(find.byKey(const ValueKey('recover-event')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Event saved'), findsOneWidget);
      expect(find.textContaining('event-recovered.meow'), findsWidgets);
      expect(File(eventPath).readAsBytesSync(), bytes);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );

  testWidgets(
    'an event written over while open says so and carries on in the copy kept',
    (tester) async {
      fixture(path: eventPath).dispose();
      final older = p.join(directory.path, 'older');
      File(eventPath).copySync(older);
      await start(tester);
      // Something is saved, so the file differs from the older one.
      await tester.tap(find.text('Pairings'));
      await tester.pumpAndSettle();
      Process.runSync('cp', [older, eventPath]);
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.text('Event file written over'), findsOneWidget);
      expect(find.textContaining('Event saved'), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.text('Open that copy'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('event-file-problem')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      expect(find.textContaining('event-kept-r'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );
}
