// Event details save when the panel is left, like every other form, and an
// edit that cannot be saved holds the panel open and names its field.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/event_panel.dart';
import 'package:meow_chess/ui/theme.dart';

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

void main() {
  setUpAll(loadInter);

  Finder field(String key) => find.byKey(ValueKey('event-$key'));
  final save = find.byKey(const ValueKey('save-event'));
  final notice = find.byKey(const ValueKey('undo-notice'));
  final held = find.byKey(const ValueKey('event-held'));

  Future<void> openDetails(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('event-details')));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String value) async {
    await tester.ensureVisible(field(key));
    await tester.pumpAndSettle();
    await tester.enterText(field(key), value);
    await tester.pump();
  }

  testWidgets('leaving Event details saves the edit, with Undo', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    final other = c.event!.sections.last.id;
    for (final (i, leave) in <Future<void> Function()>[
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tap(find.byTooltip('Close (Esc)')),
      () => tester.tap(find.text('Pairings').first),
      () => tabMenu(tester, other, 'Rename / section settings…'),
    ].indexed) {
      final before = c.event!.venue;
      await openDetails(tester);
      await type(tester, 'venue', 'Hall $i');
      await leave();
      await tester.pumpAndSettle();
      expect(c.event!.venue, 'Hall $i');
      expect(find.byType(EventPanel), findsNothing);
      expect(notice, findsOneWidget);
      expect(c.workspaceState.read('draft-event') ?? '', isEmpty);
      await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
      await tester.pumpAndSettle();
      expect(c.event!.venue, before);
      c.change('Keep', c.event!.copy(venue: 'Hall $i'));
      await tester.tap(find.text('Players').first);
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong field holds Event details open and is brought to view', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1200, 640));
    final revision = c.event!.revision;
    await openDetails(tester);
    await type(tester, 'endDate', '2020-01-01');
    // Somewhere the wrong field is out of sight.
    await tester.ensureVisible(field('notes'));
    await tester.pumpAndSettle();
    for (final leave in <Future<void> Function()>[
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tap(find.byTooltip('Close (Esc)')),
      () => tester.tap(find.text('Pairings').first),
    ]) {
      await leave();
      await tester.pumpAndSettle();
      expect(find.byType(EventPanel), findsOneWidget);
      expect(held, findsOneWidget);
      expect(
        find
            .descendant(
              of: field('endDate'),
              matching: find.byType(EditableText),
            )
            .hitTestable(),
        findsOneWidget,
      );
      // Half a row is too narrow for the sentence: the field turns red and
      // the sentence stands under the row.
      expect(
        tester.widget<TextField>(field('endDate')).decoration!.error,
        isNotNull,
      );
      final sentence = find.byKey(const ValueKey('event-endDate-problem'));
      expect(sentence.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(sentence).dy,
        greaterThan(tester.getBottomLeft(field('endDate')).dy),
      );
      expect(
        tester.widget<TextField>(field('name')).decoration!.errorText,
        isNull,
      );
    }
    expect(c.event!.revision, revision);
    expect(notice, findsNothing);
    // Discard draft is the way out without saving.
    await tester.tap(find.text('Discard draft'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EventPanel), findsNothing);
    expect(c.event!.revision, revision);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Save stays in reach without scrolling and never moves', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1200, 640));
    await openDetails(tester);
    expect(save.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    final spot = tester.getRect(save);
    await type(tester, 'name', 'Winter Open');
    expect(tester.getRect(save), spot);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(c.event!.name, 'Winter Open');
    expect(find.byType(EventPanel), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('short fields share a row, and typing moves nothing', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    await openDetails(tester);
    Rect at(String key) => tester.getRect(field(key));
    for (final row in [
      ['date', 'endDate'],
      ['city', 'state', 'zip'],
    ]) {
      expect({for (final key in row) at(key).top}, hasLength(1));
      expect(at(row.first).left, at('name').left);
      expect(at(row.last).right, at('name').right);
    }
    // A time control goes from unreadable to one without a delay to a whole
    // one as it is typed; the fields under it stay where they are.
    final venue = at('venue');
    for (final typed in ['', 'G', 'G/60', 'G/60 d5']) {
      await tester.enterText(field('time'), typed);
      await tester.pump();
      expect(at('venue'), venue, reason: typed);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('at large text the short fields stand under each other', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, scale: 1.5);
    await openDetails(tester);
    expect(
      tester.getRect(field('state')).top,
      greaterThan(tester.getRect(field('city')).top),
    );
    expect(
      tester.getRect(field('state')).width,
      tester.getRect(field('name')).width,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an export fix lands on what it names, inside a group too', (
    tester,
  ) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    final s = c.event!.sections.single;
    c.change(
      'FIDE',
      c.event!.copy(sections: [s.copy(fideRated: true, unrated: false)]),
    );
    tester.view.physicalSize = const Size(400, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (asked, key) in [
      ('zip', 'event-zip'),
      ('affiliate', 'event-affiliate'),
      ('deputies', 'event-deputy1'),
      ('tiebreaks', 'event-group-tiebreaks'),
      ('online', 'event-online'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: meowTheme(Brightness.light),
          home: Scaffold(
            body: EventPanel(
              key: ValueKey(asked),
              controller: c,
              initialField: asked,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(ValueKey(key));
      expect(target.hitTestable(), findsOneWidget, reason: asked);
      final cursor = FocusManager.instance.primaryFocus!.context! as Element;
      var inside = false;
      cursor.visitAncestorElements((e) {
        if (e.widget.key == ValueKey(key)) inside = true;
        return !inside;
      });
      expect(inside, isTrue, reason: asked);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the settings for every event are in Help, one press away', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    await openDetails(tester);
    expect(find.byKey(const ValueKey('api-key')), findsNothing);
    await type(tester, 'venue', 'Hall');
    final settings = find.byKey(const ValueKey('event-settings'));
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings);
    await tester.pumpAndSettle();
    // Like any other way out, it saves what was typed.
    expect(c.event!.venue, 'Hall');
    expect(find.byType(EventPanel), findsNothing);
    expect(find.text('Settings for every event'), findsOneWidget);
    expect(find.text('Default rating category'), findsOneWidget);
    expect(find.byKey(const ValueKey('api-key')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Typed in the search box, it is the first thing found.
    await tester.tap(find.byKey(const ValueKey('help')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('help-search')),
      'api key',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    debugPrint(
      [
        for (final t in tester.widgetList<Text>(find.byType(Text))) t.data,
      ].join('|'),
    );
    expect(find.byKey(const ValueKey('api-key')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving Set up saves it, and holds on a wrong number', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    final s = c.event!.sections.first;
    final rounds = find.byKey(ValueKey('set-up-rounds-${s.id}'));
    await tester.tap(find.byKey(const ValueKey('set-up-sections')));
    await tester.pumpAndSettle();
    await tester.enterText(rounds, '99');
    await tester.pump();
    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('set-up-held')), findsOneWidget);
    expect(c.event!.sections.first.plannedRounds, s.plannedRounds);
    await tester.enterText(rounds, '5');
    await tester.pump();
    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('set-up')), findsNothing);
    expect(c.event!.sections.first.plannedRounds, 5);
    expect(notice, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
