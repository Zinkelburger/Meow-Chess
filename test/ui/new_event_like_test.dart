import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/main.dart';
import 'package:path/path.dart' as p;

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const open = MethodChannel('meow_chess/file_open');
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-template-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(open, (call) async {
      if (call.method == 'ready') return <String>[];
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(open, null);
    directory.deleteSync(recursive: true);
  });

  testWidgets('Duplicate event copies a recent event\'s set-up only', (
    tester,
  ) async {
    final source = p.join(directory.path, 'friday-blitz.meow');
    final c = fixture(count: 8, format: Format.swiss, path: source);
    c.change(
      'Announce',
      c.event!.copy(name: 'Friday Blitz', timeControl: 'G/5 d0'),
    );
    c.dispose();
    File(
      p.join(directory.path, 'library.json'),
    ).writeAsStringSync(jsonEncode([source]));
    File(
      p.join(directory.path, 'settings.json'),
    ).writeAsStringSync(jsonEncode({'tournamentsFolder': directory.path}));
    final destination = p.join(
      directory.path,
      'Friday Blitz 2',
      'friday-blitz-2.meow',
    );
    // A laptop window (the brief's fidelity target). At the 800x600 test
    // default the welcome header pushes the one-line copy note just below
    // the fold of the lazily built list, so it was never found on screen.
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('new-event-like')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(
      find.text(
        'Copies the set-up of Friday Blitz, not its players or results: '
        'Sections Quad 1, Quad 2 · '
        'time control G/5 d0',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('new-event-name')),
      'Friday Blitz 2',
    );
    await tester.tap(find.text('Create event'));
    await tester.pumpAndSettle();
    // The new event is now open in the workspace, which holds the file's
    // lock; close the app before reading it back.
    await tester.pumpWidget(const SizedBox());
    final repository = SqliteEventRepository(destination);
    addTearDown(repository.close);
    final made = repository.load()!;
    expect(made.name, 'Friday Blitz 2');
    expect(made.timeControl, 'G/5 d0');
    expect(made.players, isEmpty);
    expect(made.sections.map((s) => s.name), ['Quad 1', 'Quad 2']);
    expect(made.sections.every((s) => s.players.isEmpty), isTrue);
    expect(made.sections.every((s) => s.format == Format.swiss), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a duplicate is backed up where its original is, beside its '
      'copies', (tester) async {
    final source = p.join(directory.path, 'friday.meow');
    final backups = Directory(p.join(directory.path, 'copies'))..createSync();
    final c = fixture(count: 8, format: Format.swiss, path: source);
    c.useBackupFolder(backups.path);
    final id = c.event!.id;
    c.dispose();
    final theirs = backups.listSync().whereType<File>().single;
    final bytes = theirs.readAsBytesSync();
    File(
      p.join(directory.path, 'library.json'),
    ).writeAsStringSync(jsonEncode([source]));
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<Event> duplicate(String name) async {
      await tester.pumpWidget(
        MeowApp(
          dataDirectory: directory,
          defaultTournamentsFolder: p.join(directory.path, 'Events'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Duplicate event…').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('new-event-name')),
        name,
      );
      await tester.tap(find.text('Create event'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      return SqliteEventRepository.peek(
        p.join(
          directory.path,
          'Events',
          name,
          '${name.toLowerCase().replaceAll(' ', '-')}.meow',
        ),
      )!;
    }

    // The same name, so only the event's ID tells the copies apart.
    final made = await duplicate('Saturday Quads');
    expect(made.backupFolder, backups.path);
    final copies = [
      for (final f in backups.listSync())
        SqliteEventRepository.peek(f.path)!.id,
    ];
    expect(copies.toSet(), {id, made.id});
    expect(theirs.readAsBytesSync(), bytes);

    // With the stick out, its empty place is not taken for it.
    backups.renameSync(p.join(directory.path, 'pulled'));
    Directory(backups.path).createSync();
    expect((await duplicate('Next Week')).backupFolder, isEmpty);
    expect(backups.listSync(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
