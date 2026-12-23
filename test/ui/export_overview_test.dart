// Export opens saying where each of its jobs stands, and lists what stops the
// rating report under the place each problem is fixed.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/membership.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/prize_panel.dart';
import 'package:meow_chess/ui/reports_view.dart';
import 'package:meow_chess/ui/result_correction_panel.dart';
import 'package:meow_chess/ui/results_view.dart';
import 'package:meow_chess/ui/saved_files.dart';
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
    expect(event, findsOne);
    for (final fix in [
      'Edit chief TD ID',
      'Edit affiliate ID',
      'Edit city',
      'Edit state',
      'Edit ZIP code',
    ]) {
      expect(find.descendant(of: event, matching: find.text(fix)), findsOne);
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
      ('repair-event-null-city', 'event-city'),
      ('repair-event-null-state', 'event-state'),
      ('repair-event-null-zip', 'event-zip'),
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

  testWidgets('the site saved from its link leaves the cursor where it is', (
    tester,
  ) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    await tester.ensureVisible(k('repair-event-null-city'));
    await tester.pumpAndSettle();
    await tester.tap(k('repair-event-null-city'));
    await tester.pumpAndSettle();
    await tester.enterText(k('event-city'), 'Boston');
    await tester.enterText(k('event-state'), 'MA');
    await tester.enterText(k('event-zip'), '02116');
    final at = tester.getRect(k('event-zip'));
    final problems = ratingPreflight(c.event!).length;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect((c.event!.city, c.event!.zip), ('Boston', '02116'));
    expect(ratingPreflight(c.event!), hasLength(problems - 3));
    expect(tester.getRect(k('event-zip')), at);
    expect(tester.widget<TextField>(k('event-zip')).focusNode!.hasFocus, true);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('memberships to settle stand open under Before you upload, and '
      'hold nothing back', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    final [a, b, ...] = c.event!.players;
    Player dated(Player p, String date) => p.copy(
      membershipEvidence: statedMembership(
        p.memberId,
        date,
        provider: membershipByHand,
      ),
    );
    c.change(
      'Fill in the report',
      c.event!.copy(
        tdId: '12345678',
        affiliateId: 'A6012345',
        city: 'Boston',
        state: 'MA',
        zip: '02116',
        players: [
          dated(a, '2001-01-31'),
          b,
          for (final p in c.event!.players.skip(2)) dated(p, '2099-01-31'),
        ],
      ),
    );
    await openExport(tester, c);
    expect(within('jump-us-chess', 'Ready to generate'), findsOne);
    expect(tester.widget<FilledButton>(k('generate-dbf')).enabled, isTrue);
    expect(within('rating-checks', 'Before you upload'), findsOne);
    expect(find.textContaining('Membership not current on'), findsOne);
    expect(
      find.textContaining('Membership not checked for ${b.name}'),
      findsOne,
    );
    // One refresh there answers it for all six, so there is one link.
    expect(find.text('Go to Players'), findsOne);
    expect(k('repair-player-${b.id}-memberExpires'), findsNothing);
    // The states missing are the only thing US Chess does not ask for.
    expect(within('rating-checks', 'Optional · 1'), findsOne);
    await tester.ensureVisible(k('repair-player-${a.id}-memberExpires'));
    await tester.pumpAndSettle();
    await tester.tap(k('repair-player-${a.id}-memberExpires'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(k('panel-memberExpires')).focusNode!.hasFocus,
      isTrue,
    );
    await tester.ensureVisible(find.text('Go to Players'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go to Players'));
    await tester.pumpAndSettle();
    expect(k('refresh-uscf'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Finish & export opens Export at its top; its tab keeps the '
      'place', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    await openExport(tester, c);
    double offset() => tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(
                of: k('awards'),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!
        .offset;
    await tester.tap(k('jump-us-chess'));
    await tester.pumpAndSettle();
    final place = offset();
    expect(place, greaterThan(0));
    await tester.tap(k('page-results'));
    await tester.pumpAndSettle();
    await tester.tap(k('page-reports'));
    await tester.pumpAndSettle();
    expect(offset(), place);
    await tester.tap(k('page-results'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish & export'));
    await tester.pumpAndSettle();
    expect(offset(), 0);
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

  testWidgets('saving the files moves nothing below, and a later change says '
      'so', (tester) async {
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
    recordSavedFiles(c, usChessFiles, '/tmp/r', c.event!);
    await tester.tap(k('jump-us-chess'));
    (tester.element(find.byType(ReportsView))).markNeedsBuild();
    await tester.pumpAndSettle();
    expect(find.textContaining('DBF files saved to /tmp/r'), findsOne);
    expect(within('jump-us-chess', 'DBF files saved'), findsOne);
    expect(tester.getTopLeft(k('report-details')), details);

    // A prize is not in the files.
    final s = c.event!.sections.first;
    c.change(
      'Edit prizes',
      c.event!.copy(
        sections: [
          s.copy(prizes: s.prizes.copy(basedOn: 3)),
          ...c.event!.sections.skip(1),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(within('jump-us-chess', 'DBF files saved'), findsOne);
    expect(find.textContaining('They match the event as it is now'), findsOne);

    c.change('Edit event details', c.event!.copy(city: 'Cambridge'));
    await tester.pumpAndSettle();
    // The saved files no longer say what the event says.
    expect(
      within('jump-us-chess', 'Changed since the files were saved'),
      findsOne,
    );
    expect(find.textContaining('Newer changes are not included'), findsOne);
    // Until the change is taken back.
    c.undo();
    await tester.pumpAndSettle();
    expect(within('jump-us-chess', 'DBF files saved'), findsOne);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a quad whose last games are decided by players leaving is '
      'finished on Awards as on Pairings', (tester) async {
    final c = fixture();
    addTearDown(c.dispose);
    final [one, two] = c.event!.sections;
    c.change(
      'Announce prizes',
      c.event!.copy(
        sections: [
          for (final s in c.event!.sections)
            s.copy(
              prizes: PrizeTable.fromJson({
                'list': [
                  {'id': 'a', 'kind': 'place', 'place': 1, 'cents': 6000},
                ],
              }),
            ),
        ],
      ),
    );
    // The top seed of Quad 1 wins every game; its 2nd and 4th seeds go home
    // after round 2. All of Quad 2 goes home after round 1.
    for (final (section, rounds) in [(0, 2), (1, 1)]) {
      for (var r = 0; r < rounds; r++) {
        for (final g in c.pairingEvent.sections[section].rounds[r].games) {
          c.recordResult(
            g.id,
            g.white == one.players.first
                ? Outcome.whiteWin
                : g.black == one.players.first
                ? Outcome.blackWin
                : Outcome.draw,
          );
        }
      }
    }
    c.setWithdrawn([one.players[1], one.players[3], ...two.players], true);
    await openExport(tester, c);
    String progress(Section s) =>
        tester.widget<Text>(k('awards-progress-${s.id}')).data!;
    expect(progress(one), 'Final');
    expect(progress(two), 'Final');
    expect(within('jump-awards', '1 to hand out'), findsOne);
    expect(find.textContaining('Results are still coming in'), findsNothing);
    expect(find.textContaining('3 pts', findRichText: true), findsWidgets);

    // Nobody is left in Quad 2, and each place that says so gives the reason.
    expect(find.text('Every player left early'), findsOne);
    expect(find.textContaining('32C3'), findsNothing);
    await tester.ensureVisible(k('edit-prizes-${two.id}'));
    await tester.pumpAndSettle();
    await tester.tap(k('edit-prizes-${two.id}'));
    await tester.pumpAndSettle();
    expect(
      find.text('Every player left early, so nobody can win this.'),
      findsOne,
    );

    await tester.ensureVisible(k('print-prizes'));
    await tester.pumpAndSettle();
    await tester.tap(k('print-prizes'));
    await tester.pump();
    expect(tester.widget<Text>(k('print-scope')).data, 'Round 3');
    // The other sheets it leads to count those rounds too.
    await tester.tap(k('print-kind-standings'));
    await tester.pump();
    expect(tester.widget<Text>(k('print-scope')).data, 'Round 3');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an awards sheet printed while quads play says the round they '
      'have played', (tester) async {
    final c = finished();
    addTearDown(c.dispose);
    // As after round 1: the rest is taken back.
    c.change(
      'Take back rounds',
      c.event!.copy(
        sections: [
          for (final s in c.event!.sections) s.copy(rounds: [s.rounds.first]),
        ],
      ),
    );
    await openExport(tester, c);
    await tester.ensureVisible(k('print-prizes'));
    await tester.pumpAndSettle();
    await tester.tap(k('print-prizes'));
    await tester.pump();
    expect(tester.widget<Text>(k('print-scope')).data, 'Round 1');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('with no prizes, the fund form and Add prize are both in view '
      'and the fund has one field', (tester) async {
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await openExport(tester, c);
    final id = c.event!.sections.single.id;
    await tester.tap(k('jump-awards'));
    await tester.pumpAndSettle();
    await tester.tap(k('edit-prizes-$id'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(k('quick-fund')).focusNode!.hasFocus, true);
    for (final key in ['quick-fund', 'quick-create', 'add-prize']) {
      expect(k(key).hitTestable(), findsOne, reason: key);
    }
    expect(k('prize-fund'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PrizeTablePanel),
        matching: find.textContaining('No prizes yet'),
      ),
      findsNothing,
    );
    expect(
      tester.getTopLeft(k('prize-based-on')).dy,
      greaterThan(tester.getBottomLeft(k('add-prize')).dy),
    );
    // With a prize, the announced fund is there to change, and the cursor is
    // in the new prize's cash.
    await tester.tap(k('add-prize'));
    await tester.pumpAndSettle();
    expect(k('prize-fund'), findsOne);
    tester.testTextInput.enterText('75');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(c.event!.sections.single.prizes.list.single.cents, 7500);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('correcting a result says that awards handed out and saved files '
      'are out of date, and leads to Export', (tester) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    c.change(
      'Announce prizes',
      c.event!.copy(
        sections: [
          c.event!.sections.single.copy(
            prizes: PrizeTable.fromJson({
              'list': [
                {'id': 'a', 'kind': 'place', 'place': 1, 'cents': 6000},
                {'id': 'b', 'kind': 'place', 'place': 2, 'cents': 4000},
              ],
            }),
          ),
        ],
      ),
    );
    for (var round = 0; round < 2; round++) {
      c.post((await tester.runAsync(() => c.propose()))!);
      for (final g in c.event!.sections.single.rounds.last.games) {
        c.recordResult(g.id, Outcome.whiteWin);
      }
    }
    await openExport(tester, c);

    Future<void> correct(Outcome outcome) async {
      await tester.tap(k('page-results'));
      await tester.pumpAndSettle();
      openResultCorrection(
        tester.element(find.byType(ResultsView)),
        c,
        c.event!.sections.single.rounds.first.games.first.id,
        outcome: outcome,
      );
      await tester.pumpAndSettle();
      await tester.tap(k('apply-correction'));
      await tester.pumpAndSettle();
      expect(find.text('Result corrected'), findsOne);
    }

    // Nothing is handed out or saved: nothing to say.
    await correct(Outcome.draw);
    expect(k('correction-export'), findsNothing);
    await tester.tap(k('correction-undo'));
    await tester.pumpAndSettle();

    await tester.tap(k('page-reports'));
    await tester.pumpAndSettle();
    final open = find.byWidgetPredicate(
      (w) =>
          w is PlainCheckbox &&
          '${w.key}'.contains('handed-') &&
          w.value == false,
    );
    while (open.evaluate().isNotEmpty) {
      await tester.ensureVisible(open.first);
      await tester.tap(open.first);
      await tester.pumpAndSettle();
    }
    c.repository.writePreference('lastExport', '/tmp/r|${c.event!.revision}');
    Future<void> check(Matcher found) async {
      await tester.tap(k('check-event'));
      await tester.pumpAndSettle();
      expect(find.textContaining('See Export.'), found);
      await tester.tap(k('check-event'));
      await tester.pumpAndSettle();
    }

    await check(findsNothing);
    await correct(Outcome.blackWin);
    expect(
      within(
        'correction-export',
        'Awards already handed out have changed. '
            'The saved rating files are out of date.',
      ),
      findsOne,
    );
    await tester.tap(k('correction-to-export'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportsView), findsOne);
    expect(find.byType(ResultCorrectionPanel), findsNothing);
    expect(find.textContaining('to settle'), findsOne);

    // Check event says the same, and follows the ticks beside it.
    await check(findsOne);
    await tester.tap(k('check-event'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Awards already handed out have changed. '
        'The saved rating files are out of date. See Export.',
      ),
      findsOne,
    );
    expect(k('check-to-export').hitTestable(), findsOne);
    final owing = find.byWidgetPredicate(
      (w) =>
          w is PlainCheckbox &&
          ('${w.key}'.contains('handed-') || '${w.key}'.contains('settled-')) &&
          w.value == false,
    );
    while (owing.evaluate().isNotEmpty) {
      await tester.ensureVisible(owing.first);
      await tester.pumpAndSettle();
      await tester.tap(owing.first);
      await tester.pumpAndSettle();
    }
    expect(
      find.text('The saved rating files are out of date. See Export.'),
      findsOne,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
