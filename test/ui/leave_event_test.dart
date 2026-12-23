import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/main.dart';
import 'package:path/path.dart' as p;

import '../support.dart';
import 'workspace_host.dart';

/// Every way out of an event, with something typed in an open form: it is
/// saved, or the event stays open on what is wrong with it.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const files = MethodChannel('meow_chess/file_open');
  late Directory directory;
  late String eventPath, other;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-leave-');
    eventPath = p.join(directory.path, 'event.meow');
    other = p.join(directory.path, 'other.meow');
    fixture(path: eventPath, format: Format.swiss).dispose();
    fixture(path: other, format: Format.swiss).dispose();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MeowApp(dataDirectory: directory, initialPath: eventPath),
    );
    await tester.pumpAndSettle();
  }

  /// The window's X; whether it was let go.
  Future<bool> closeWindow(WidgetTester tester) async {
    late ByteData? reply;
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.platform.name,
      SystemChannels.platform.codec.encodeMethodCall(
        const MethodCall('System.requestAppExit'),
      ),
      (data) => reply = data,
    );
    await tester.pumpAndSettle();
    final answer = SystemChannels.platform.codec.decodeEnvelope(reply!) as Map;
    return answer['response'] == 'exit';
  }

  Future<void> openOther(WidgetTester tester) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      files.name,
      files.codec.encodeMethodCall(MethodCall('open', [other])),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));
  Event saved() => SqliteEventRepository.peek(eventPath)!;

  Future<void> typeRating(
    WidgetTester tester,
    String page,
    String rating,
  ) async {
    await tester.tap(key('page-$page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Player 03').first);
    await tester.pumpAndSettle();
    await tester.enterText(key('panel-rating'), rating);
    await tester.pump();
    expect(
      find.text('Not saved yet · saves when this card closes'),
      findsOneWidget,
    );
  }

  bool cursorIn(WidgetTester tester, String field) => tester
      .widget<EditableText>(
        find.descendant(of: key(field), matching: find.byType(EditableText)),
      )
      .focusNode
      .hasFocus;

  for (final page in ['players', 'results']) {
    testWidgets('a rating typed on a card on $page is saved on the way out', (
      tester,
    ) async {
      await start(tester);
      await typeRating(tester, page, '1501');
      await tester.tap(find.byTooltip('Close event'));
      await tester.pumpAndSettle();
      expect(find.text('Recent events'), findsOneWidget);
      expect(saved().player('p3').rating, 1501);

      await tester.tap(find.text('Saturday Quads').first);
      await tester.pumpAndSettle();
      await typeRating(tester, page, '1502');
      expect(await closeWindow(tester), isTrue);
      expect(saved().player('p3').rating, 1502);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a rating typed on a card is saved before another file opens', (
    tester,
  ) async {
    await start(tester);
    await typeRating(tester, 'results', '1501');
    await openOther(tester);
    expect(SqliteEventRepository.ownsPath(other), isTrue);
    expect(saved().player('p3').rating, 1501);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong rating holds the card open, and the window once', (
    tester,
  ) async {
    await start(tester);
    await typeRating(tester, 'results', 'strong');
    Future<void> held(String how) async {
      expect(key('panel-error'), findsOneWidget, reason: how);
      expect(key('player-card-held'), findsOneWidget, reason: how);
      expect(cursorIn(tester, 'panel-rating'), isTrue, reason: how);
      expect(SqliteEventRepository.ownsPath(eventPath), isTrue, reason: how);
    }

    for (final (how, leave) in <(String, Future<void> Function())>[
      ('close event', () => tester.tap(find.byTooltip('Close event'))),
      ('another page', () => tester.tap(key('page-reports'))),
      ('another panel', () => tester.tap(key('event-details'))),
    ]) {
      await leave();
      await tester.pumpAndSettle();
      await held(how);
    }
    expect(await closeWindow(tester), isFalse);
    await held('window');
    // Nobody is trapped: the second try goes, and the edit is still a draft.
    expect(await closeWindow(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(saved().player('p3').rating, 1850);
    final file = SqliteEventRepository(eventPath);
    addTearDown(file.close);
    expect(file.readPreference('draft-player-p3'), contains('strong'));
  });

  testWidgets('Event details are saved, or hold the window once', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(key('event-details'));
    await tester.pumpAndSettle();
    await tester.enterText(key('event-venue'), 'Church hall');
    await openOther(tester);
    expect(saved().venue, 'Church hall');
    await openOther(tester);

    await tester.tap(key('event-details'));
    await tester.pumpAndSettle();
    await tester.enterText(key('event-date'), 'soon');
    await tester.pump();
    expect(await closeWindow(tester), isFalse);
    expect(cursorIn(tester, 'event-date'), isTrue);
    expect(find.text('Use a valid YYYY-MM-DD date.'), findsOneWidget);
    expect(await closeWindow(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Section settings hold off another file once', (tester) async {
    await start(tester);
    final section = saved().sections.first;
    await tabMenu(tester, section.id, 'Rename / section settings…');
    final name = find
        .descendant(
          of: find.byWidgetPredicate(
            (w) => '${w.key}'.contains('section-settings-panel'),
          ),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(name, '');
    await tester.pump();
    await openOther(tester);
    expect(SqliteEventRepository.ownsPath(eventPath), isTrue);
    expect(find.text('Enter the name.'), findsOneWidget);
    // Put right, it saves and lets the other event open.
    await tester.enterText(name, 'Premier');
    await tester.pump();
    await openOther(tester);
    expect(SqliteEventRepository.ownsPath(other), isTrue);
    expect(saved().sections.first.name, 'Premier');
    await tester.pumpWidget(const SizedBox());
  });

  /// Export, the prizes of the first section, with the $50 it has.
  Future<String> openPrizes(WidgetTester tester) async {
    await tester.tap(key('page-reports'));
    await tester.pumpAndSettle();
    final id = saved().sections.first.id;
    await tester.ensureVisible(key('edit-prizes-$id'));
    await tester.pumpAndSettle();
    await tester.tap(key('edit-prizes-$id'));
    await tester.pumpAndSettle();
    if (saved().sections.first.prizes.list.isEmpty) {
      await tester.tap(key('add-prize'));
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('50');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    return saved().sections.first.prizes.list.single.id;
  }

  Prize prize() => saved().sections.first.prizes.list.single;

  testWidgets('a prize being typed is saved before the window closes or '
      'another file opens', (tester) async {
    await start(tester);
    final id = await openPrizes(tester);
    expect(prize().cents, 5000);
    await tester.enterText(key('prize-label-$id'), 'Champion');
    await openOther(tester);
    expect(SqliteEventRepository.ownsPath(other), isTrue);
    expect(prize().label, 'Champion');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    await start(tester);
    await openPrizes(tester);
    await tester.enterText(key('prize-cents-$id'), '200');
    expect(await closeWindow(tester), isTrue);
    expect(prize().cents, 20000);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a prize amount that is no number holds every way out once, '
      'with the cursor in it', (tester) async {
    await start(tester);
    final id = await openPrizes(tester);
    final cash = 'prize-cents-$id';
    final open = saved().sections.last.id;
    for (final (how, leave) in <(String, Future<void> Function())>[
      ('close event', () => tester.tap(find.byTooltip('Close event'))),
      ('another page', () => tester.tap(key('page-players'))),
      ('another panel', () => tester.tap(key('edit-prizes-$open'))),
      ('Done', () => tester.tap(key('prizes-done'))),
      ('Esc', () => tester.sendKeyEvent(LogicalKeyboardKey.escape)),
      ('window', () async => expect(await closeWindow(tester), isFalse)),
    ]) {
      await tester.enterText(key(cash), '2oo $how');
      // As a mouse press elsewhere does before its click arrives, and with
      // another field saved since, which clears the message.
      if (how == 'another page') {
        await tester.enterText(key('prize-label-$id'), 'Champion');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(key('prize-error'), findsNothing);
      }
      await leave();
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(key('prize-error')).data,
        'Cash must be a dollar amount.',
        reason: how,
      );
      expect(cursorIn(tester, cash), isTrue, reason: how);
      expect(find.text('2oo $how'), findsOne, reason: how);
      expect(SqliteEventRepository.ownsPath(eventPath), isTrue, reason: how);
    }
    // Nobody is trapped: the second try goes, and the prize is as it was.
    expect(await closeWindow(tester), isTrue);
    expect((prize().cents, prize().label), (5000, 'Champion'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with a mouse, a wrong prize amount holds Done and a page tab '
      'too', (tester) async {
    await start(tester);
    final id = await openPrizes(tester);
    for (final way in ['prizes-done', 'page-players']) {
      await tester.enterText(key('prize-cents-$id'), '2oo $way');
      await tester.tap(key(way), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(key('prize-error'), findsOne, reason: way);
      expect(cursorIn(tester, 'prize-cents-$id'), isTrue, reason: way);
    }
    // Put right, it saves and goes.
    await tester.enterText(key('prize-cents-$id'), '75');
    await tester.tap(key('page-players'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(key('prizes-done'), findsNothing);
    expect(prize().cents, 7500);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('an error bar does not follow into the next event', (
    tester,
  ) async {
    await start(tester);
    final missing = p.join(directory.path, 'missing.meow');
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      files.name,
      files.codec.encodeMethodCall(MethodCall('open', [missing])),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    await openOther(tester);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
