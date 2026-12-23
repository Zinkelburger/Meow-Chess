import 'dart:io';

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
