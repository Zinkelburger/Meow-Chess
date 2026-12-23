// Export opens saying where each of its jobs stands, and lists what stops the
// rating report under the place each problem is fixed.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/reports_view.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/ui/workspace.dart';

import '../support.dart';

Finder k(String key) => find.byKey(ValueKey(key));

Finder within(String key, String text) =>
    find.descendant(of: k(key), matching: find.text(text));

/// Two quads with two prizes each, every game played.
TournamentController finished() {
  final c = fixture();
  c.change(
    'Announce prizes',
    c.event!.copy(
      sections: [
        for (final s in c.event!.sections)
          s.copy(
            prizes: PrizeTable.fromJson({
              'basedOn': 0,
              'list': [
                {
                  'id': 'a',
                  'kind': 'place',
                  'place': 1,
                  'cents': 0,
                  'item': 'Trophy',
                },
                {
                  'id': 'b',
                  'kind': 'place',
                  'place': 2,
                  'cents': 0,
                  'item': 'Medal',
                },
              ],
            }),
          ),
      ],
    ),
  );
  for (final g in c.pairingEvent.games.toList()) {
    c.recordResult(g.id, Outcome.whiteWin);
  }
  return c;
}

Future<void> openExport(WidgetTester tester, TournamentController c) async {
  tester.view.physicalSize = const Size(1366, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: meowTheme(Brightness.light),
      home: Workspace(
        controller: c,
        path: ':memory:',
        onClose: () {},
        onTheme: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Export').first);
  await tester.pumpAndSettle();
}

void main() {
  // The app's own letters: the test font is twice as wide, and whether a
  // line holds its words is what some of these check.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  testWidgets('a finished event shows the report has problems at once, and '
      'the overview goes there', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    final problems = ratingPreflight(c.event!).length;
    expect(problems, greaterThan(1));
    expect(within('jump-us-chess', '$problems problems to fix'), findsOne);
    expect(within('jump-awards', '4 to hand out'), findsOne);
    final overview = tester.getRect(k('export-overview'));
    expect(overview.bottom, lessThan(768));

    await tester.tap(k('jump-us-chess'));
    await tester.pumpAndSettle();
    // The report is at the top of what scrolls, its title has the focus,
    // and the overview has not moved.
    expect(
      FocusManager.instance.primaryFocus!.debugLabel,
      'US Chess report heading',
    );
    expect(tester.getRect(k('export-overview')), overview);
    final top = tester.getTopLeft(k('rating-report')).dy;
    expect(top, greaterThanOrEqualTo(overview.bottom));
    expect(top, lessThan(overview.bottom + 40));

    await tester.tap(k('jump-awards'));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'awards heading');
    expect(tester.getTopLeft(k('awards')).dy, lessThan(overview.bottom + 40));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the overview counts down as awards are handed out', (
    tester,
  ) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    final ticks = find.byWidgetPredicate(
      (w) => w is PlainCheckbox && '${w.key}'.contains('handed-'),
    );
    expect(ticks, findsNWidgets(4));
    for (final left in ['3 to hand out', '2 to hand out', '1 to hand out']) {
      final open = find.byWidgetPredicate(
        (w) =>
            w is PlainCheckbox &&
            '${w.key}'.contains('handed-') &&
            w.value == false,
      );
      await tester.ensureVisible(open.first);
      await tester.tap(open.first);
      await tester.pump();
      expect(within('jump-awards', left), findsOne);
    }
    final last = find.byWidgetPredicate(
      (w) => w is PlainCheckbox && w.value == false,
    );
    await tester.ensureVisible(last.first);
    await tester.tap(last.first);
    await tester.pump();
    expect(within('jump-awards', 'All handed out'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('awards wait while games are still to play', (tester) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await openExport(tester, c);
    expect(within('jump-awards', 'No prizes yet'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('each problem is named once, under the place that fixes it, '
      'with a fix of its own', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    for (final message in ratingPreflight(c.event!)) {
      expect(within('rating-checks', message), findsOne, reason: message);
    }
    // One block for each place, however many problems it fixes.
    final event = find.byKey(
      const ValueKey(('fix-place', 'Event details', true)),
    );
    final report = find.byKey(
      const ValueKey(('fix-place', 'Report details', true)),
    );
    expect(event, findsOne);
    expect(report, findsOne);
    for (final (place, fixes) in [
      (event, ['Edit chief TD ID', 'Edit affiliate ID']),
      (report, ['Edit city', 'Edit state', 'Edit ZIP code']),
    ]) {
      for (final fix in fixes) {
        expect(find.descendant(of: place, matching: find.text(fix)), findsOne);
      }
    }
    expect(within('rating-checks', 'Edit event details'), findsNothing);
    expect(within('rating-checks', 'Edit report details'), findsNothing);
    // The words of a fix start under the heading of their column.
    expect(
      tester.getTopLeft(find.text('Edit city')).dx,
      moreOrLessEquals(tester.getTopLeft(find.text('Fix')).dx, epsilon: .5),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every fix lands the cursor in its own field', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    for (final (fix, field) in [
      ('repair-event-null-td', 'event-td'),
      ('repair-event-null-affiliate', 'event-affiliate'),
      ('repair-report-null-city', 'report-city'),
      ('repair-report-null-state', 'report-state'),
      ('repair-report-null-zip', 'report-zip'),
    ]) {
      await tester.ensureVisible(k(fix));
      await tester.pumpAndSettle();
      await tester.tap(k(fix));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(k(field)).focusNode!.hasFocus,
        isTrue,
        reason: fix,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty event is sent to Players', (tester) async {
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('New event');
    addTearDown(c.dispose);
    await openExport(tester, c);
    await tester.tap(find.text('Go to Players'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportsView), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('typing the site and saving the files move nothing below', (
    tester,
  ) async {
    final c = finished();
    addTearDown(c.dispose);
    c.change(
      'Fill in the report',
      c.event!.copy(
        tdId: '12345678',
        affiliateId: 'A6012345',
        city: 'Boston',
        state: 'MA',
        zip: '02116',
      ),
    );
    await openExport(tester, c);
    expect(ratingPreflight(c.event!), isEmpty);
    expect(within('jump-us-chess', 'Ready to generate'), findsOne);

    // The files are made: only what they are called changes.
    await tester.tap(k('jump-us-chess'));
    await tester.pumpAndSettle();
    final details = tester.getTopLeft(k('report-details'));
    c.repository.writePreference('lastExport', '/tmp/r|${c.event!.revision}');
    await tester.tap(k('jump-us-chess'));
    (tester.element(find.byType(ReportsView))).markNeedsBuild();
    await tester.pumpAndSettle();
    expect(find.textContaining('DBF files saved to /tmp/r'), findsOne);
    expect(within('jump-us-chess', 'DBF files saved'), findsOne);
    expect(tester.getTopLeft(k('report-details')), details);

    await tester.ensureVisible(k('rating-summary'));
    await tester.pumpAndSettle();
    final below = tester.getTopLeft(k('rating-summary'));
    await tester.enterText(k('report-city'), 'Cambridge');
    await tester.pump();
    expect(find.text('Save'), findsOne);
    expect(tester.getTopLeft(k('rating-summary')), below);
    // Clear of the overview, under which the page scrolls.
    await Scrollable.ensureVisible(
      tester.element(find.text('Save')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    expect(c.event!.city, 'Boston');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(c.event!.city, 'Cambridge');
    // The saved files no longer say what the event says.
    expect(
      within('jump-us-chess', 'Changed since the files were saved'),
      findsOne,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
