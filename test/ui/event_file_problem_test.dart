import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/main.dart';
import 'package:meow_chess/ui/workspace_status.dart';
import 'package:path/path.dart' as p;

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const save = MethodChannel('meow_chess/file_save');
  late Directory directory;
  late String eventPath;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-file-problem-');
    eventPath = p.join(directory.path, 'event.meow');
    fixture(path: eventPath).dispose();
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(save, null);
    directory.deleteSync(recursive: true);
  });

  Future<void> start(WidgetTester tester, {String? open}) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MeowApp(dataDirectory: directory, initialPath: open),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a deleted event file stops "Event saved" and a copy carries on',
    (tester) async {
      await start(tester, open: eventPath);
      expect(find.byKey(const ValueKey('event-file-problem')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      File(eventPath).deleteSync();
      // Noticed by the periodic look, with nothing entered meanwhile.
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.byKey(const ValueKey('event-file-problem')), findsOneWidget);
      expect(find.textContaining('Event saved'), findsNothing);
      expect(find.text('Event file moved or deleted'), findsOneWidget);
      // Told inline: nothing opens over the workspace.
      expect(find.byType(Dialog), findsNothing);
      final copy = p.join(directory.path, 'carry-on.meow');
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        save,
        (_) async => copy,
      );
      await tester.tap(find.text('Save a copy…'));
      await tester.pumpAndSettle();
      // Now working in the copy, which is a file again.
      expect(File(copy).existsSync(), isTrue);
      expect(find.byKey(const ValueKey('event-file-problem')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      expect(find.textContaining('carry-on.meow'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );

  testWidgets('a save still on its way is not called saved, and does not move '
      'the rest', (tester) async {
    Future<Offset> show({required bool saving, String? problem}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceStatusBar(
              savedAt: 'today 14:05',
              saving: saving,
              fileProblem: problem,
              backup: 'Download a copy',
              summary: '8 players',
              onBackups: () {},
              workspaceStateFailed: false,
              onRetryWorkspaceState: () {},
            ),
          ),
        ),
      );
      return tester.getTopLeft(find.byKey(const ValueKey('status-backup')));
    }

    final saved = await show(saving: false);
    expect(find.textContaining('Event saved'), findsOneWidget);
    final saving = await show(saving: true);
    // Kept for its width, but neither painted nor read out.
    expect(
      tester
          .widget<Visibility>(
            find.ancestor(
              of: find.textContaining('Event saved'),
              matching: find.byType(Visibility),
            ),
          )
          .visible,
      isFalse,
    );
    expect(find.text('Saving…'), findsOneWidget);
    expect(saving, saved);
    await show(saving: false, problem: 'Not saved');
    expect(find.textContaining('Event saved'), findsNothing);
    expect(find.text('Not saved'), findsOneWidget);
  });

  testWidgets('Duplicate event only reads the event it copies from', (
    tester,
  ) async {
    final gone = p.join(directory.path, 'gone.meow');
    File(
      p.join(directory.path, 'library.json'),
    ).writeAsStringSync(jsonEncode([gone, eventPath]));
    final bytes = File(eventPath).readAsBytesSync();
    await start(tester);
    await tester.tap(find.byKey(const ValueKey('new-event-like')));
    await tester.pumpAndSettle();
    // The first recent event is missing: nothing is made in its place.
    expect(find.text('That event could not be read.'), findsOneWidget);
    expect(File(gone).existsSync(), isFalse);
    await chooseOption(
      tester,
      find.byKey(const ValueKey('new-event-template')),
      'Saturday Quads',
    );
    expect(
      find.textContaining('Copies the set-up of Saturday Quads'),
      findsOneWidget,
    );
    // Redrawing does not read it again, and reading never changed it.
    await tester.enterText(
      find.byKey(const ValueKey('new-event-name')),
      'Next week',
    );
    await tester.pumpAndSettle();
    expect(File(eventPath).readAsBytesSync(), bytes);
    expect(
      directory.listSync().map((f) => p.basename(f.path)).toSet(),
      {'event.meow', 'library.json', 'logs'}.intersection(
        directory.listSync().map((f) => p.basename(f.path)).toSet(),
      ),
    );
    expect(File('$eventPath-wal').existsSync(), isFalse);
    expect(File('$eventPath-shm').existsSync(), isFalse);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
