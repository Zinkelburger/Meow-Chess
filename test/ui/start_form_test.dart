import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/main.dart';
import 'package:meow_chess/ui/brand.dart';
import 'package:meow_chess/ui/start_page.dart';
import 'package:path/path.dart' as p;

import '../support.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('meow_chess/file_open');
  late Directory directory;

  // The room kept for the form is measured in the real type.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-start-');
    final recent = [
      for (var i = 0; i < 6; i++) '${directory.path}/Saturday $i.meow',
      // One whose file is gone, which cannot be opened.
      '${directory.path}/Gone.meow',
    ];
    for (final path in recent.take(6)) {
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

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1366, 768),
    double text = 1,
    String folder = 'Meow-Chess',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MeowApp(
        dataDirectory: directory,
        defaultTournamentsFolder: '${directory.path}/$folder',
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A real mouse click: the page's text selection sees it too.
  Future<void> click(WidgetTester tester, Finder target) =>
      tester.tap(target, kind: PointerDeviceKind.mouse);

  /// Where everything that is not the form stands.
  Map<String, Rect> places(WidgetTester tester) => {
    'logo': tester.getRect(find.byType(MeowLogo)),
    'title': tester.getRect(find.text('Meow Chess')),
    'theme': tester.getRect(find.byTooltip('Dark mode')),
    'heading': tester.getRect(find.text('Recent events')),
    'first event': tester.getRect(find.byType(EventRow).first),
  };

  final name = find.byKey(const ValueKey('new-event-name'));
  final change = find.byKey(const ValueKey('choose-tournaments-folder'));
  EditableText field(WidgetTester tester) => tester.widget<EditableText>(
    find.descendant(of: name, matching: find.byType(EditableText)),
  );

  for (final (size, text) in [
    (const Size(1366, 768), 1.0),
    (const Size(1000, 700), 1.0),
    // Under the logo, for want of room beside it.
    (const Size(800, 1000), 1.0),
    (const Size(1366, 1200), 1.5),
    // A phone, or a sliver of a window: one field under the other.
    (const Size(390, 1000), 1.0),
  ]) {
    for (final (label, button) in [
      ('New event', find.text('New event')),
      ('Duplicate event', find.byKey(const ValueKey('new-event-like'))),
      ('a row\'s Duplicate', find.byTooltip('Duplicate event…').first),
    ]) {
      testWidgets('$label puts the cursor in Event name and moves nothing '
          '(${size.width.toInt()} wide, text $text)', (tester) async {
        // Long enough to be cut on every screen.
        await start(
          tester,
          size: size,
          text: text,
          folder: 'Chess/${'Tournaments of the club ' * 6}/Meow-Chess',
        );
        final before = places(tester);
        await click(tester, button);
        await tester.pump();
        await tester.pump();
        expect(places(tester), before);
        expect(field(tester).focusNode.hasFocus, isTrue);
        final changeAt = tester.getRect(change);
        // Enter with no name says so, and leaves the cursor there.
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Enter the event name.'), findsOneWidget);
        expect(field(tester).focusNode.hasFocus, isTrue);
        expect(places(tester), before);
        // Typing at once goes into the field, and still moves nothing.
        tester.testTextInput.enterText('Friday Blitz');
        await tester.pumpAndSettle();
        expect(field(tester).controller.text, 'Friday Blitz');
        expect(places(tester), before);
        expect(tester.getRect(change), changeAt);
        // Esc brings the buttons back.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(name, findsNothing);
        expect(places(tester), before);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('on a laptop, recent events show without scrolling', (
    tester,
  ) async {
    await start(tester);
    // Beside the logo, under the wordmark and in line with it.
    final title = tester.getRect(find.text('Meow Chess'));
    final button = tester.getRect(find.byKey(const ValueKey('new-event')));
    expect(button.left, title.left);
    expect(button.top, greaterThan(title.bottom));
    final logo = tester.getRect(find.byType(MeowLogo));
    expect(button.bottom, lessThan(logo.bottom));
    final whole = [
      for (final row in find.byType(EventRow).evaluate())
        if (tester.getRect(find.byWidget(row.widget)).bottom <= 768) row,
    ];
    expect(whole.length, greaterThanOrEqualTo(5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what stands under the wordmark cannot move the header', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [360.0, 800.0, 1040.0]) {
      tester.view.physicalSize = Size(width, 2000);
      Future<List<Rect>> header(double actions) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  WelcomeBrandHeader(
                    logoKey: GlobalKey(),
                    showLogo: true,
                    light: true,
                    onTheme: () {},
                    actions: SizedBox(height: actions),
                  ),
                ],
              ),
            ),
          ),
        );
        return [
          for (final part in [
            find.byType(MeowLogo),
            find.text('Meow Chess'),
            find.byType(IconButton),
          ])
            tester.getRect(part),
        ];
      }

      final alone = await header(0);
      expect(alone.first.topLeft, Offset.zero);
      expect(alone[1].center.dy, closeTo(alone.first.center.dy, .01));
      expect(await header(900), alone);
    }
  });

  testWidgets('an event that cannot be opened says so and moves nothing', (
    tester,
  ) async {
    await start(tester, size: const Size(1366, 900));
    final before = places(tester);
    await click(tester, find.text('Gone'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('start-error')), findsOneWidget);
    expect(places(tester), before);
    await tester.pumpWidget(const SizedBox());

    // From a row far down, the message is brought into view.
    await start(tester, size: const Size(1366, 500));
    await tester.scrollUntilVisible(find.text('Gone'), 100);
    await tester.pumpAndSettle();
    await click(tester, find.text('Gone'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('start-error')).hitTestable(),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a resized window keeps the name typed and the cursor', (
    tester,
  ) async {
    await start(tester);
    await click(tester, find.text('New event'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('Friday Blitz');
    await tester.pumpAndSettle();
    for (final width in [700.0, 380.0, 1366.0]) {
      tester.view.physicalSize = Size(width, 768);
      await tester.pumpAndSettle();
      expect(field(tester).controller.text, 'Friday Blitz');
      expect(field(tester).focusNode.hasFocus, isTrue, reason: '$width');
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the form makes the event it names', (tester) async {
    await start(tester);
    await click(tester, find.text('New event'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('Friday Blitz');
    await tester.pump();
    await click(tester, find.text('Create event'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(
      File(
        p.join(
          directory.path,
          'Meow-Chess',
          'Friday Blitz',
          'friday-blitz.meow',
        ),
      ).existsSync(),
      isTrue,
    );
  });

  testWidgets('a name that is taken is said in the form, and moves nothing', (
    tester,
  ) async {
    Directory(
      p.join(directory.path, 'Meow-Chess', 'Friday Blitz'),
    ).createSync(recursive: true);
    File(
      p.join(directory.path, 'Meow-Chess', 'Friday Blitz', 'notes.txt'),
    ).createSync();
    await start(tester);
    final before = places(tester);
    await click(tester, find.text('New event'));
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('Friday Blitz');
    await tester.pump();
    await click(tester, find.text('Create event'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.textContaining('Friday Blitz already exists'), findsOneWidget);
    expect(field(tester).focusNode.hasFocus, isTrue);
    expect(places(tester), before);
    tester.testTextInput.enterText('Friday Blitz 2');
    await tester.pump();
    expect(find.byKey(const ValueKey('new-event-problem')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('the duplicate form tells events of the same name apart', () {
    expect(
      eventChoices([
        (path: 'a', name: 'Quads', about: 'Quads'),
        (path: 'b', name: 'Quads', about: 'Quads 2'),
        (path: 'c', name: 'Quads', about: '~/Downloads'),
        (path: 'd', name: 'Friday Blitz', about: '/…/USB'),
      ]),
      [
        ('a', 'Quads'),
        ('b', 'Quads 2'),
        ('c', 'Quads · ~/Downloads'),
        ('d', 'Friday Blitz'),
      ],
    );
  });

  testWidgets('a row that changes what it says stays as tall', (tester) async {
    // As the browser's list does when a row asks before deleting.
    Future<double> tall(String line, List<Widget> actions) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EventList(
              rows: [EventRow(title: 'Quads', line: line, actions: actions)],
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(EventRow)).height;
    }

    final listed = await tall('Changed today 14:05 · ${'long ' * 80}', [
      EventAction(tooltip: 'Delete', icon: Icons.delete, onPressed: () {}),
    ]);
    final asking = await tall('Download a copy first', [
      TextButton(onPressed: () {}, child: const Text('Delete')),
      TextButton(onPressed: () {}, child: const Text('Keep')),
    ]);
    expect(asking, listed);
  });

  testWidgets('opening the form and typing rebuild only the form', (
    tester,
  ) async {
    await start(tester);
    var built = 0;
    debugOnRebuildDirtyWidget = (element, _) => built++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final watch = Stopwatch()..start();
    await click(tester, find.text('New event'));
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
    expect(opening.$1, lessThan(250));
    expect(typing.$1, lessThan(175));
    await tester.pumpWidget(const SizedBox());
  });
}
