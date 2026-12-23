import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/main.dart';
import 'package:meow_chess/ui/workspace.dart';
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
      expect(find.byKey(const ValueKey('status-warning')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      File(eventPath).deleteSync();
      // Noticed by the periodic look, with nothing entered meanwhile.
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.byKey(const ValueKey('status-warning')), findsOneWidget);
      expect(find.textContaining('Event saved'), findsNothing);
      expect(find.textContaining('Event file moved'), findsOneWidget);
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
      expect(find.byKey(const ValueKey('status-warning')), findsNothing);
      expect(find.textContaining('Event saved'), findsOneWidget);
      expect(find.textContaining('carry-on.meow'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );

  final inApp = find.byType(Workspace);

  /// The three ways out of an event; each says whether it was let go.
  Future<bool> leave(WidgetTester tester, String how) async {
    switch (how) {
      case 'the window':
        late ByteData? reply;
        await binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.platform.name,
          SystemChannels.platform.codec.encodeMethodCall(
            const MethodCall('System.requestAppExit'),
          ),
          (data) => reply = data,
        );
        await tester.pumpAndSettle();
        final answer =
            SystemChannels.platform.codec.decodeEnvelope(reply!) as Map;
        return answer['response'] == 'exit';
      case 'Close event':
        await tester.tap(find.byTooltip('Close event'));
        await tester.pumpAndSettle();
        return inApp.evaluate().isEmpty;
      default:
        final other = p.join(directory.path, 'other.meow');
        const files = MethodChannel('meow_chess/file_open');
        await binding.defaultBinaryMessenger.handlePlatformMessage(
          files.name,
          files.codec.encodeMethodCall(MethodCall('open', [other])),
          (_) {},
        );
        await tester.pumpAndSettle();
        return SqliteEventRepository.ownsPath(other);
    }
  }

  for (final how in ['the window', 'Close event', 'another file']) {
    testWidgets(
      'with the event file gone, $how waits once, on Save a copy',
      (tester) async {
        fixture(path: p.join(directory.path, 'other.meow')).dispose();
        await start(tester, open: eventPath);
        final c = tester.widget<Workspace>(inApp).controller;
        // Not noticed yet by the look taken every few seconds.
        File(eventPath).deleteSync();
        Future<void> held() async {
          expect(await leave(tester, how), isFalse);
          expect(find.byKey(const ValueKey('status-warning')), findsOneWidget);
          expect(
            Focus.of(tester.element(find.text('Save a copy…'))).hasPrimaryFocus,
            isTrue,
          );
        }

        await held();
        // What is entered after that is as easily lost.
        c.savePlayer(c.event!.player('p0').copy(rating: 1999));
        await tester.pumpAndSettle();
        await held();
        // Nobody is trapped.
        expect(await leave(tester, how), isTrue);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      skip: Platform.isWindows,
    );
  }

  testWidgets(
    'a half-typed card does not trap Close event once the file was written over',
    (tester) async {
      final other = p.join(directory.path, 'other.meow');
      fixture(path: other, count: 4).dispose();
      await start(tester, open: eventPath);
      await tester.tap(find.text('Player 03').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('panel-rating')),
        '1433',
      );
      await tester.pump();
      File(eventPath).writeAsBytesSync(File(other).readAsBytesSync());
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('Open that copy'), findsOneWidget);
      expect(await leave(tester, 'Close event'), isFalse);
      expect(find.byKey(const ValueKey('panel-error')), findsOneWidget);
      expect(await leave(tester, 'Close event'), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
    skip: Platform.isWindows,
  );

  testWidgets('a save still on its way is not called saved, and does not move '
      'the rest', (tester) async {
    Future<Offset> show({required bool saving, bool saved = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceStatusBar(
              savedAt: 'today 14:05',
              saving: saving,
              saved: saved,
              backup: 'Download a copy',
              path: '/events/club.meow',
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
    expect(await show(saving: false, saved: false), saved);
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
