// Splitting off, adding, moving and deleting: what goes with the change is
// said beside it, and nothing on screen moves to say so.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';

import '../support.dart';
import 'inter.dart';
import 'staged_move_test.dart' show tick;
import 'workspace_host.dart';

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(loadInter);

  Future<void> open(WidgetTester tester, TournamentController c) =>
      mountWorkspace(tester, c, size: const Size(1366, 768));

  Future<void> press(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// The tests' two sections as an Open over a capped U1800, with the rule
  /// that playing up takes a rating within 200 of the cap.
  void capped(TournamentController c) {
    final [top, low] = c.event!.sections;
    c.change(
      'Rule',
      c.event!.copy(
        playUpLimit: 200,
        sections: [
          top.copy(name: 'Open'),
          low.copy(name: 'U1800', ratingCeiling: 1850),
        ],
      ),
    );
  }

  bool enabled(WidgetTester tester) =>
      tester.widget<FilledButton>(k('create-section')).enabled;

  group('new section', () {
    // After an import the form is open already; pressing the button then must
    // not put it away.
    testWidgets('the button shows the form and never closes it', (
      tester,
    ) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      await open(tester, c);
      await press(tester, k('new-section'));
      await tester.enterText(k('new-section-name'), 'Novice');
      await tester.pump();
      await press(tester, k('new-section'));
      expect(k('new-section-panel'), findsOneWidget);
      expect(
        find.descendant(
          of: k('new-section-name'),
          matching: find.text('Novice'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ticked players leave a paired round that has not started', (
      tester,
    ) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      c.post((await tester.runAsync(() => c.propose()))!);
      final a = c.event!.sections.first;
      final two = a.players.take(2).toList();
      await open(tester, c);
      for (final id in two) {
        await tick(tester, id);
      }
      await press(tester, k('selection-new-section'));
      expect(find.textContaining('Unpairs ${a.name}'), findsOneWidget);
      expect(find.text('Unpair and create'), findsOneWidget);
      await tester.enterText(k('new-section-name'), 'Top');
      await tester.enterText(k('new-section-rounds'), '3');
      await press(tester, k('create-section'));
      expect(c.event!.sections.last.players, two);
      expect(c.event!.sections.first.rounds, isEmpty);
      expect(
        find.textContaining('${a.name} round 1 is no longer paired'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ticked players of a started round make no empty section', (
      tester,
    ) async {
      final c = fixture(format: Format.swiss);
      addTearDown(c.dispose);
      c.post((await tester.runAsync(() => c.propose()))!);
      final a = c.event!.sections.first;
      c.recordResult(a.rounds.single.games.first.id, Outcome.draw);
      await open(tester, c);
      await tick(tester, a.players.first);
      await press(tester, k('selection-new-section'));
      expect(enabled(tester), isFalse);
      expect(
        find.text(
          'None of the ticked players can go in: their sections have started',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Enter in the name goes on to Rounds, and only Create checks '
        'them, moving nothing', (tester) async {
      final c = fixture(count: 4);
      addTearDown(c.dispose);
      await open(tester, c);
      await press(tester, k('new-section'));
      await tester.enterText(k('new-section-name'), 'Extra');
      await tester.pumpAndSettle();
      List<Rect> places() => [
        for (final key in [
          'new-section-name',
          'new-section-rounds',
          'new-section-doubleGames',
          'new-section-ratedBy',
          'create-section',
        ])
          tester.getRect(k(key)),
      ];
      final before = places();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(k('new-section-rounds-problem'), findsNothing);
      expect(places(), before);
      // Typing goes to Rounds now.
      tester.testTextInput.enterText('40');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(k('new-section-rounds')).controller!.text,
        '40',
      );
      await press(tester, k('create-section'));
      expect(k('new-section-rounds-problem').hitTestable(), findsOneWidget);
      expect(places(), before);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('who goes in is listed first as it opens, and stays put', (
      tester,
    ) async {
      final c = fixture(count: 4);
      addTearDown(c.dispose);
      c.savePlayer(Player(id: 'loose', name: 'Late Kid', rating: 1500));
      await open(tester, c);
      await press(tester, k('new-section'));
      double top(String pool) => tester.getRect(k('pool-$pool')).top;
      expect(top('unassigned'), lessThan(top('ticked')));
      expect(k('pool-unassigned').hitTestable(), findsOneWidget);
      // Asked right after the rounds, before what is seldom changed.
      expect(
        top('unassigned'),
        greaterThan(tester.getRect(k('new-section-rounds')).bottom),
      );
      for (final rare in ['doubleGames', 'ratedBy']) {
        expect(
          tester.getRect(k('new-section-$rare')).top,
          greaterThan(tester.getRect(k('pool-none')).bottom),
          reason: rare,
        );
      }
      await tester.ensureVisible(k('pool-none'));
      await press(tester, k('pool-none'));
      expect(top('unassigned'), lessThan(top('ticked')));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Quads start on everyone when too few are left out, and a '
        'grey Create says why', (tester) async {
      final c = fixture();
      addTearDown(c.dispose);
      c.savePlayer(Player(id: 'loose', name: 'Late Kid', rating: 1500));
      await open(tester, c);
      await press(tester, k('new-section'));
      expect(find.text('Create with 1 player'), findsOneWidget);
      await press(tester, find.text('Quads'));
      expect(enabled(tester), isTrue);
      expect(find.text('Create 2 sections'), findsOneWidget);
      // Back again nobody is taken out of a section.
      await press(tester, find.text('Swiss'));
      expect(find.text('Create with 1 player'), findsOneWidget);
      // A group the director chose stays chosen.
      await tester.ensureVisible(k('pool-unassigned'));
      await press(tester, k('pool-unassigned'));
      await tester.ensureVisible(find.text('Quads'));
      await press(tester, find.text('Quads'));
      expect(enabled(tester), isFalse);
      expect(
        find.text('Quads need at least four players').hitTestable(),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('adding someone already in says so and moves nothing', (
    tester,
  ) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    final s = c.event!.sections.single;
    c.savePlayer(c.event!.players.first.copy(name: 'Jarek Jessop'));
    final jarek = c.event!.players.first;
    await open(tester, c);
    await press(tester, find.text('Add player').first);
    String note() => tester.widget<Text>(k('panel-already-in')).data!.trim();
    final add = find.widgetWithText(FilledButton, 'Add');
    List<Rect> places() => [
      for (final f in [k('panel-memberId'), k('panel-rating'), add])
        tester.getRect(f),
    ];
    final before = places();
    expect(note(), isEmpty);
    await tester.enterText(k('panel-name'), 'Jarek Jesop');
    await tester.pumpAndSettle();
    expect(note(), 'Already in ${s.name}: Jarek Jessop, 2000');
    expect(places(), before);
    // Two people can share a name, and two IDs are two people.
    await tester.enterText(k('panel-memberId'), '12999999');
    await tester.pumpAndSettle();
    expect(note(), isEmpty);
    await tester.enterText(k('panel-memberId'), '');
    await press(tester, add);
    expect(c.event!.players, hasLength(5));
    expect(find.textContaining('Added Jarek Jesop'), findsOneWidget);
    // With his ID it is refused, and the last Add is no longer reported.
    await tester.enterText(k('panel-name'), 'Someone Else');
    await tester.enterText(k('panel-memberId'), jarek.memberId);
    await press(tester, add);
    expect(c.event!.players, hasLength(5));
    expect(k('panel-error').hitTestable(), findsOneWidget);
    expect(find.textContaining('Added Jarek Jesop'), findsNothing);
    expect(places(), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('deleting a section says whom it leaves in none', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final s = c.event!.sections.last;
    await open(tester, c);
    await tabMenu(tester, s.id, 'Delete section');
    expect(
      find.textContaining('Deleted ${s.name}. 4 players are in no section.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ticked players moved up are named when rated too low', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    // Players 4 to 7 are rated 1800 to 1650; playing up takes 1700.
    c.savePlayer(c.event!.players.last.copy(rating: 1600));
    capped(c);
    final [top, low] = c.event!.sections;
    await open(tester, c);
    await tick(tester, low.players.first);
    await tick(tester, low.players.last);
    await press(tester, k('move-to-${top.id}'));
    expect(c.event!.sections.first.players, hasLength(6));
    final said = find.textContaining('Moved 2 players to Open.');
    expect(said, findsOneWidget);
    expect(
      tester.widget<Text>(said).data,
      allOf(
        contains('takes 1650 or more'),
        contains('Outside that: Player 07 (1600).'),
      ),
    );
    await press(tester, k('done-undo'));
    expect(c.event!.sections.first.players, hasLength(4));

    // Paired and not started: said before the move, with no reason asked.
    c.post((await tester.runAsync(() => c.propose()))!);
    await tester.pumpAndSettle();
    await tick(tester, low.players.last);
    await press(tester, k('move-to-${top.id}'));
    expect(
      tester.widget<Text>(k('move-range')).data,
      contains('Player 07 (1600)'),
    );
    expect(k('move-reason'), findsNothing);
    await press(tester, find.text('Unpair and move'));
    expect(c.event!.sections.first.players, hasLength(5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one player is one player', (tester) async {
    final c = fixture(count: 4, format: Format.swiss);
    addTearDown(c.dispose);
    c.createSections(
      [c.event!.players.last.id],
      format: Format.swiss,
      name: 'Solo',
    );
    final solo = c.event!.sections.last;
    await open(tester, c);
    expect(
      find.descendant(
        of: k('section-chip-${solo.id}'),
        matching: find.text('1 player'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('1 players', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
