import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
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
        ..execute('DELETE FROM player WHERE rowid=1')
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
      expect(
        find.textContaining('written over this event file'),
        findsOneWidget,
      );
      expect(find.textContaining('Event saved'), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(find.text('Open that copy'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('status-warning')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      expect(find.textContaining('event-kept-r'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );

  testWidgets('an event that differs from its history opens and can go back', (
    tester,
  ) async {
    fixture(path: eventPath).dispose();
    sqlite3.open(eventPath)
      ..execute(r"UPDATE event SET data=json_set(data,'$.name','Altered')")
      ..close();
    await start(tester);
    expect(find.text('Altered'), findsWidgets);
    expect(find.textContaining('the event details'), findsOneWidget);
    await tester.tap(find.text('Go back to the last save'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-notice')), findsNothing);
    expect(find.text('Altered'), findsNothing);
    expect(find.text('Saturday Quads'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('results reach the backup folder while the round goes on', (
    tester,
  ) async {
    final backups = Directory(p.join(directory.path, 'backups'))..createSync();
    final c = fixture(path: eventPath);
    c.useBackupFolder(backups.path);
    c.post((await tester.runAsync(c.propose))!);
    final game = c.event!.games.first.id;
    c.dispose();
    final before = backups.listSync().length;
    await start(tester);
    await tester.pump(const Duration(seconds: 11));
    expect(backups.listSync(), hasLength(before), reason: 'nothing entered');
    await tester.tap(find.text('Pairings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('score-$game-w')).first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    expect(
      SqliteEventRepository.peek(
        eventPath,
      )!.games.firstWhere((g) => g.id == game).outcome,
      Outcome.whiteWin,
    );
    // The copy is made and checked in the background, in real time.
    await tester.pump(const Duration(seconds: 11));
    // Until it is checked it stands there under a .partial name.
    bool copied() {
      final files = backups.listSync();
      return files.length != before &&
          !files.any((f) => f.path.contains('.partial'));
    }

    await tester.runAsync(() async {
      for (var i = 0; i < 200 && !copied(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    final copies = backups.listSync().map((f) => f.path).toList()..sort();
    expect(copies, hasLength(before + 1));
    expect(
      copies
          .map((path) => SqliteEventRepository.peek(path)!)
          .where((e) => e.games.any((g) => g.outcome == Outcome.whiteWin)),
      hasLength(1),
      reason: 'the new copy has the result',
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
