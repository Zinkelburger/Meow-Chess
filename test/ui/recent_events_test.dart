import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/main.dart';

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('meow_chess/file_open');
  late Directory directory;
  late File event;
  late File library;
  late List<MethodCall> reveals;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-recent-');
    event = File('${directory.path}/Saturday café #1.meow')
      ..writeAsStringSync('unchanged');
    library = File('${directory.path}/library.json')
      ..writeAsStringSync(jsonEncode([event.path]));
    reveals = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'ready') return <String>[];
      reveals.add(call);
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  testWidgets('folder button reveals the event and leaves the list intact', (
    tester,
  ) async {
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    final reveal = find.byTooltip(RegExp('^View in file explorer'));
    final duplicate = find.byTooltip('Duplicate event…');
    // The recent list sits below the start actions; scroll it into view.
    await tester.scrollUntilVisible(reveal, 100);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(reveal).dx,
      lessThan(tester.getCenter(duplicate).dx),
    );
    // Only an event whose file has gone can be taken off the list.
    expect(find.byTooltip('Remove from recent events'), findsNothing);

    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(reveals.single.method, 'reveal');
    expect(reveals.single.arguments, event.absolute.path);
    expect(find.text('Recent events'), findsOneWidget);
    expect(find.textContaining('Could not open this event'), findsNothing);
    expect(jsonDecode(library.readAsStringSync()), [event.path]);
    expect(event.readAsStringSync(), 'unchanged');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('duplicating from a row fills in that event', (tester) async {
    final others = [
      for (var i = 0; i < 11; i++)
        File('${directory.path}/Event $i.meow')..writeAsStringSync('other'),
    ];
    library.writeAsStringSync(
      jsonEncode([for (final f in others) f.path, event.path]),
    );
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text('Saturday café #1'),
      matching: find.byType(ListTile),
    );
    final button = find.descendant(
      of: row,
      matching: find.byTooltip('Duplicate event…'),
    );
    await tester.scrollUntilVisible(button, 100);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    // The form is at the top, in view, and not set to the first event.
    expect(
      find.byKey(const ValueKey('new-event-name')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('new-event-template')),
        matching: find.text('Saturday café #1'),
      ),
      findsOneWidget,
    );
    expect(event.readAsStringSync(), 'unchanged');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('FIDE features start off, and Help turns them on for good', (
    tester,
  ) async {
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    expect(find.text('Open event…'), findsOneWidget);
    expect(find.text('Import FIDE report'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    // From inside an event: Help, the FIDE article, its switch.
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final path = '${directory.path}/quads.meow';
    fixture(count: 4, path: path).dispose();
    await tester.pumpWidget(
      MeowApp(key: UniqueKey(), dataDirectory: directory, initialPath: path),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('help')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('help-search')), 'fide');
    await tester.pumpAndSettle();
    final article = find.text('FIDE-rated sections');
    await tester.ensureVisible(article);
    await tester.tap(article);
    await tester.pumpAndSettle();
    final mode = find.byKey(const ValueKey('fide-mode'));
    await tester.ensureVisible(mode);
    expect(tester.widget<PlainCheckRow>(mode).value, isFalse);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(tester.widget<PlainCheckRow>(mode).value, isTrue);
    await tester.pumpWidget(const SizedBox());

    // Remembered at the next launch.
    await tester.pumpWidget(
      MeowApp(key: UniqueKey(), dataDirectory: directory),
    );
    await tester.pumpAndSettle();
    expect(find.text('Import FIDE report'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing a missing event drops every spelling of its path', (
    tester,
  ) async {
    final alias = '${directory.path}/./${event.path.split('/').last}';
    library.writeAsStringSync(jsonEncode([event.path, alias]));
    event.deleteSync();
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();

    final remove = find.byTooltip('Remove from recent events').first;
    await tester.scrollUntilVisible(find.text('Recent events'), 100);
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('Recent events'), findsNothing);
    expect(jsonDecode(library.readAsStringSync()), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('file explorer failures are shown without removing the event', (
    tester,
  ) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'ready') return <String>[];
      throw PlatformException(code: 'reveal_failed', message: 'File not found');
    });
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip(RegExp('^View in file explorer')),
      100,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(RegExp('^View in file explorer')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not show this file in the file explorer.'),
      findsOneWidget,
    );
    expect(find.text('Recent events'), findsOneWidget);
    expect(jsonDecode(library.readAsStringSync()), [event.path]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('file times are read when the list changes, not on each build', (
    tester,
  ) async {
    await tester.pumpWidget(MeowApp(dataDirectory: directory));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('Changed today'), 100);
    expect(find.textContaining('Changed today'), findsOneWidget);
    event.deleteSync();
    // A rebuild alone shows what was read, without touching the disk.
    await tester.tap(find.byTooltip('Dark mode'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Changed today'), findsOneWidget);
    // Coming back to the app reads the files again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('File not found'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('a folder is named only when it tells the TD something', () {
    const home = '/home/td', tournaments = '$home/Documents/Meow-Chess';
    RecentEvent at(String path, String name, {bool missing = false}) =>
        RecentEvent(
          path,
          name: name,
          modified: missing ? null : DateTime(2026),
          missing: missing,
        );
    List<String?> folders(List<RecentEvent> events) =>
        recentFolders(events, tournaments: tournaments, home: home);

    expect(
      folders([
        // Where the TD expects it.
        at('$tournaments/Fall Open/fall-open.meow', 'Fall Open'),
        // Elsewhere: the folder it is kept in, not its own, which only
        // repeats its name.
        at('$home/Downloads/spring.meow', 'Spring Open'),
        at('/run/media/td/USB/Friday Blitz/friday-blitz.meow', 'Friday Blitz'),
        at('$home/Dropbox/Club/2026/Quads/quads.meow', 'Quads'),
        // Gone: where to look for it.
        at('/media/STICK/winter.meow', 'Winter Open', missing: true),
      ]),
      [null, '~/Downloads', '/…/USB', '~/…/2026', '/media/STICK'],
    );
  }, skip: Platform.isWindows);

  test('events of the same name say what tells them apart', () {
    List<String?> folders(List<String> paths) => recentFolders([
      for (final path in paths) RecentEvent(path, name: 'Quads'),
    ], tournaments: '/t');

    expect(folders(['/t/Quads/quads.meow', '/t/Quads 2/quads.meow']), [
      'Quads',
      'Quads 2',
    ]);
    // Folders of the same name in different places.
    expect(folders(['/t/Quads/quads.meow', '/usb/Quads/quads.meow']), [
      '/t',
      '/usb',
    ]);
    // Two files in one folder.
    expect(folders(['/t/Quads/quads.meow', '/t/Quads/quads-2.meow']), [
      'Quads/quads.meow',
      'Quads/quads-2.meow',
    ]);
    // Nothing shorter tells these apart.
    const alike = ['/a/b/c/x/q.meow', '/d/e/f/x/q.meow', '/a/b/c/x/r.meow'];
    expect(folders(alike), alike);
  }, skip: Platform.isWindows);

  testWidgets('a row shows its folder, and its full path on hover', (
    tester,
  ) async {
    final elsewhere = Directory('${directory.path}/Laptop bag')..createSync();
    final path = '${elsewhere.path}/quads.meow';
    fixture(count: 4, path: path).dispose();
    final gone = '${directory.path}/Laptop bag/gone.meow';
    library.writeAsStringSync(jsonEncode([path, gone]));
    await tester.pumpWidget(
      MeowApp(
        dataDirectory: directory,
        defaultTournamentsFolder: '${directory.path}/Meow-Chess',
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Remove from recent events'),
      100,
    );
    expect(
      find.textContaining(
        RegExp(r'^Changed today \d\d:\d\d · in .*Laptop bag$'),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(RegExp(r'^File not found · was in .*Laptop bag$')),
      findsOneWidget,
    );
    expect(find.byTooltip('View in file explorer\n$path'), findsOneWidget);
    // With no folder button, the line itself says where the file was.
    expect(find.byTooltip(gone), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: Platform.isWindows);

  test('a recent event describes when its file changed', () {
    final now = DateTime(2026, 10, 9, 18);
    expect(
      RecentEvent('a', modified: DateTime(2026, 10, 9, 7, 5)).describe(now),
      'Changed today 07:05',
    );
    expect(
      RecentEvent('a', modified: DateTime(2026, 3, 7, 23)).describe(now),
      'Changed Saturday, March 7',
    );
    expect(
      const RecentEvent('a', missing: true).describe(now),
      'File not found',
    );
    expect(const RecentEvent('a').describe(now), 'Could not be read');
    expect(RecentEvent.read('${directory.path}/none.meow').missing, isTrue);
    expect(RecentEvent.read(event.path).modified, isNotNull);
  });
}
