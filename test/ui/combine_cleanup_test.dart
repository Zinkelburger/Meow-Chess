import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/theme.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/ui/panels.dart';

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

void main() {
  setUpAll(loadInter);
  final confirm = find.byKey(const ValueKey('combine-confirm'));
  String preview(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('combine-preview')),
          matching: find.byType(Text),
        ),
      )
      .map((t) => t.data)
      .join('\n');

  testWidgets('combining an unpaired section removes its emptied tab', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2] = c.event!.sections;
    await mountWorkspace(tester, c);
    await tabMenu(tester, q1.id, 'Combine sections…');
    await tester.tap(find.byKey(ValueKey('combine-into-${q2.id}')));
    await tester.pump();
    expect(preview(tester), 'The 4 players of ${q1.name} join ${q2.name}.');
    // The button says what it will do.
    expect(find.text('Combine into ${q2.name} · 8 players'), findsOneWidget);
    // Nothing has been played, so no reason is asked for.
    expect(find.byKey(const ValueKey('combine-reason')), findsNothing);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(c.event!.sections.single.id, q2.id);
    expect(c.event!.sections.single.players, hasLength(8));
    expect(find.byType(CombinePanel), findsNothing);
    expect(find.byKey(ValueKey('section-chip-${q1.id}')), findsNothing);
    // The players' new section is the one shown.
    expect(find.byKey(ValueKey('section-menu-${q2.id}')), findsOneWidget);
    // The usual toast says what happened.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('undo-notice')),
        matching: find.textContaining(
          'Combined ${q1.name} into ${q2.name} and removed the empty '
          '${q1.name} tab',
        ),
      ),
      findsOneWidget,
    );
    // One step: Undo brings the tab back with its players in it.
    await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
    await tester.pumpAndSettle();
    expect(c.event!.sections.map((s) => s.id), [q1.id, q2.id]);
    expect(c.event!.sections.first.players, q1.players);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a played section keeps its games, and needs no reason', (
    tester,
  ) async {
    final c = fixture(format: Format.roundRobin);
    addTearDown(c.dispose);
    final [q1, q2] = c.event!.sections;
    c.post((await tester.runAsync(() => c.propose()))!);
    for (final g in c.event!.games.toList()) {
      c.recordResult(g.id, Outcome.draw);
    }
    await mountWorkspace(tester, c);
    await tabMenu(tester, q1.id, 'Combine sections…');
    await tester.tap(find.byKey(ValueKey('combine-into-${q2.id}')));
    await tester.pump();
    expect(
      preview(tester),
      'The 4 players of ${q1.name} join ${q2.name} from round 2, with the '
      'points they have.',
    );
    // A reason can be given; without one the record says what was done.
    expect(find.text('Reason (optional)'), findsOneWidget);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final after = {for (final s in c.event!.sections) s.id: s};
    expect(after.keys, [q1.id, q2.id]);
    expect(after[q1.id]!.players, isEmpty);
    expect(after[q1.id]!.rounds, hasLength(1));
    expect(after[q2.id]!.players, hasLength(8));
    expect(after[q2.id]!.format, Format.swiss);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('undo-notice')),
        matching: find.text('Combined ${q1.name} into ${q2.name}.'),
      ),
      findsOneWidget,
    );
    expect(c.event!.transitions.single['reason'], 'Combined sections');
    // Its tab goes with its players; its games stay under round 1.
    expect(find.byKey(ValueKey('section-chip-${q1.id}')), findsNothing);
    final old = after[q1.id]!.rounds.single.games.first;
    await tester.runAsync(() async => c.post(await c.propose(onlyReady: true)));
    await pickTab(tester, 'all');
    await tester.tap(find.byKey(const ValueKey('page-results')));
    await tester.pumpAndSettle();
    final box = find.byKey(ValueKey('score-${old.id}-w'));
    expect(find.textContaining('Round 2 of'), findsOneWidget);
    expect(box, findsNothing);
    // The merged crosstable shows round 1 where it was played, and leaves
    // out the section with nobody in it.
    expect(find.byKey(ValueKey('round-${old.white}-1')), findsOneWidget);
    expect(
      find.byKey(ValueKey('standing-score-${old.id}-${old.white}')),
      findsOneWidget,
    );
    expect(find.text('No players yet.'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('round-selector')),
        matching: find.text('1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(box, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pairings nobody has played are discarded and made again', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2] = c.event!.sections;
    // Round 1 is up in both four-player sections; no result is in.
    c.post((await tester.runAsync(() => c.propose()))!);
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
    await mountWorkspace(tester, c);
    await tabMenu(tester, q1.id, 'Combine sections…');
    // One other section: already chosen.
    expect(
      tester
          .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
          .groupValue,
      q2.id,
    );
    expect(preview(tester), contains('Round 1 is paired again with everyone.'));
    expect(find.byKey(const ValueKey('combine-reason')), findsNothing);
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.runAsync(() async {
      for (
        var i = 0;
        i < 300 &&
            (c.event!.sections.length != 1 ||
                c.event!.sections.single.rounds.isEmpty);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    final combined = c.event!.sections.single;
    expect(combined.id, q2.id);
    expect(combined.players, hasLength(8));
    // One round 1, with all eight players on four boards.
    expect(combined.rounds, hasLength(1));
    expect(combined.rounds.single.games, hasLength(4));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('undo-notice')),
        matching: find.textContaining('Round 1 is paired again with everyone'),
      ),
      findsOneWidget,
    );
    // One step: one Undo takes back both, and says what it undid.
    await tester.tap(find.byKey(const ValueKey('undo-notice-undo')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Undid: Combined ${q1.name} into ${q2.name}'),
      findsOneWidget,
    );
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
    expect(c.event!.sections.first.players, q1.players);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the preview counts players too low to play up into the section',
    (tester) async {
      final c = fixture(count: 12, format: Format.swiss);
      addTearDown(c.dispose);
      // p4–p7 (1800–1650) under 1950. With them in the Open, U1900 is the
      // step below it: playing up takes 1700.
      c.change(
        'Name the sections',
        c.event!.copy(
          playUpLimit: 200,
          sections: [
            c.event!.sections[0].copy(name: 'Open'),
            c.event!.sections[1].copy(name: 'U1950', ratingCeiling: 1950),
            c.event!.sections[2].copy(name: 'U1900', ratingCeiling: 1900),
          ],
        ),
      );
      final [open, u1950, _] = c.event!.sections;
      await mountWorkspace(tester, c);
      await tabMenu(tester, u1950.id, 'Combine sections…');
      await tester.tap(find.byKey(ValueKey('combine-pick-${open.id}')));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('combine-into-${open.id}')));
      await tester.pump();
      expect(preview(tester), contains('1 is rated outside what Open takes.'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('either section can be the one that stays', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    // p0–p3 (2000–1850) in the Open, p4–p7 under them in a capped section.
    c.change(
      'Name the sections',
      c.event!.copy(
        sections: [
          c.event!.sections[0].copy(name: 'Open'),
          c.event!.sections[1].copy(name: 'U1850', ratingCeiling: 1850),
        ],
      ),
    );
    final [open, u1850] = c.event!.sections;
    await mountWorkspace(tester, c);
    // Opened from the Open's tab, yet nothing says the Open is the one to go.
    await tabMenu(tester, open.id, 'Combine sections…');
    expect(find.text('Combine sections'), findsOneWidget);
    // Two sections: nothing to tick, only which way.
    expect(find.byKey(ValueKey('combine-pick-${open.id}')), findsNothing);
    expect(find.text('U1850 into Open'), findsOneWidget);
    expect(find.text('Open into U1850'), findsOneWidget);
    // The section whose rating range takes everyone is offered first.
    RadioGroup<String> group() =>
        tester.widget<RadioGroup<String>>(find.byType(RadioGroup<String>));
    expect(group().groupValue, open.id);
    expect(find.text('Combine into Open · 8 players'), findsOneWidget);
    expect(preview(tester), contains('The 4 players of U1850 join Open.'));
    expect(preview(tester), isNot(contains('rated outside')));

    // The other way round is one click.
    await tester.tap(find.byKey(ValueKey('combine-into-${u1850.id}')));
    await tester.pump();
    expect(group().groupValue, u1850.id);
    expect(find.text('Combine into U1850 · 8 players'), findsOneWidget);
    expect(
      preview(tester),
      'The 4 players of Open join U1850. 4 are rated outside what U1850 takes.',
    );
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(c.event!.sections.single.id, u1850.id);
    expect(c.event!.sections.single.players, hasLength(8));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('undo-notice')),
        matching: find.textContaining(
          'Combined Open into U1850 and removed the empty Open tab',
        ),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with more sections, the ones to combine are ticked', (
    tester,
  ) async {
    final c = fixture(count: 12, format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2, q3] = c.event!.sections;
    await mountWorkspace(tester, c);
    await tabMenu(tester, q1.id, 'Combine sections…');
    // The tab it was opened from is ticked; the direction waits for another.
    bool ticked(Section s) => tester
        .widget<PlainCheckRow>(find.byKey(ValueKey('combine-pick-${s.id}')))
        .value;
    expect([ticked(q1), ticked(q2), ticked(q3)], [true, false, false]);
    expect(find.byType(RadioGroup<String>), findsNothing);
    expect(preview(tester), 'Tick the section to combine with ${q1.name}.');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    // All three become one, in whichever of them is chosen.
    await tester.tap(find.byKey(ValueKey('combine-pick-${q2.id}')));
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('combine-pick-${q3.id}')));
    await tester.pump();
    expect(
      find.text('${q1.name} and ${q2.name} into ${q3.name}'),
      findsOneWidget,
    );
    expect(
      find.text('${q2.name} and ${q3.name} into ${q1.name}'),
      findsOneWidget,
    );
    final first = find.byKey(ValueKey('combine-into-${q1.id}'));
    await tester.ensureVisible(first);
    await tester.tap(first);
    await tester.pump();
    expect(
      preview(tester),
      'The 8 players of ${q2.name} and ${q3.name} join ${q1.name}.',
    );
    await tester.ensureVisible(confirm);
    expect(find.text('Combine into ${q1.name} · 12 players'), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(c.event!.sections.single.id, q1.id);
    expect(c.event!.sections.single.players, hasLength(12));
    // One step to undo, however many sections went.
    c.undo();
    expect(c.event!.sections.map((s) => s.id), [q1.id, q2.id, q3.id]);
    expect(c.event!.sections.map((s) => s.players.length), [4, 4, 4]);
    await tester.pumpWidget(const SizedBox());
  });

  /// Posts round 1 in [sections] of [c], four players each, in list order.
  void pair(TournamentController c, Iterable<Section> sections) => c.change(
    'Pair',
    c.event!.copy(
      sections: [
        for (final s in c.event!.sections)
          sections.every((x) => x.id != s.id)
              ? s
              : s.copy(
                  rounds: [
                    Round(
                      number: 1,
                      games: [
                        for (final i in [0, 1])
                          Game(
                            id: '${'gh'[i]}-${s.id}',
                            white: s.players[2 * i],
                            black: s.players[2 * i + 1],
                            board: s.boardStart + i,
                          ),
                      ],
                    ),
                  ],
                ),
      ],
    ),
  );

  test('a round with a result in still has to be finished first', () async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2] = c.event!.sections;
    pair(c, [q1, q2]);
    expect(c.combineProblem([q1.id], q2.id), isNull);
    c.recordResult('g-${q1.id}', Outcome.whiteWin);
    final refused =
        'Round 1 has begun. Enter its results in ${q1.name} and ${q2.name} '
        'first.';
    expect(c.combineProblem([q1.id], q2.id), refused);
    await expectLater(
      c.combineSections([q1.id], q2.id),
      throwsA(
        isA<TournamentException>().having((e) => e.message, 'message', refused),
      ),
    );
    // Nothing was discarded by the refused attempt.
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
  });

  test('when the pairing cannot be made the sections are combined all the '
      'same', () async {
    final c = _Unpairable(SqliteEventRepository(':memory:'));
    addTearDown(c.dispose);
    c.create('Saturday');
    c.importPlayers([
      for (var i = 0; i < 8; i++) Player(id: 'p$i', name: 'Player $i'),
    ]);
    for (final (i, name) in ['Open', 'U1200'].indexed) {
      c.createSections(
        [for (var p = 4 * i; p < 4 * i + 4; p++) 'p$p'],
        format: Format.swiss,
        name: name,
        rounds: 3,
      );
    }
    final [q1, q2] = c.event!.sections;
    pair(c, [q1, q2]);
    final done = await c.combineSections([q1.id], q2.id);
    expect(done, (paired: false, problem: 'No pairing exists.'));
    expect(c.event!.sections.single.players, hasLength(8));
    expect(c.event!.sections.single.rounds, isEmpty);
    c.undo();
    expect(c.event!.sections.map((s) => s.rounds.length), [1, 1]);
  });

  testWidgets('on a laptop the button is in view with four sections, and '
      'nothing moves when it is held back', (tester) async {
    final c = fixture(count: 16, format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2, q3, _] = c.event!.sections;
    pair(c, [q1, q2, q3]);
    c.recordResult('g-${q1.id}', Outcome.whiteWin);
    c.recordResult('h-${q1.id}', Outcome.whiteWin);
    c.recordResult('g-${q2.id}', Outcome.whiteWin);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tabMenu(tester, q1.id, 'Combine sections…');
    final spots = [
      confirm,
      find.byKey(const ValueKey('combine-preview')),
      for (final s in c.event!.sections)
        find.byKey(ValueKey('combine-pick-${s.id}')),
    ];
    List<Offset> places() => [for (final f in spots) tester.getTopLeft(f)];
    final before = places();
    expect(confirm.hitTestable(), findsOneWidget);
    // One of its results is missing: said at once, with the button grey.
    await tester.tap(find.byKey(ValueKey('combine-pick-${q2.id}')));
    await tester.pumpAndSettle();
    expect(preview(tester), contains('${q2.name} round 1 (1 to come)'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(confirm.hitTestable(), findsOneWidget);
    expect(places(), before);
    // Not started where the other has finished: that round comes first.
    final paired = c.event!.sections[2].name;
    await tester.tap(find.byKey(ValueKey('combine-pick-${q2.id}')));
    await tester.tap(find.byKey(ValueKey('combine-pick-${q3.id}')));
    await tester.pumpAndSettle();
    expect(
      preview(tester),
      'Round 1 has begun. Enter its results in $paired first.',
    );
    expect(places(), before);
    await tester.tap(find.byKey(ValueKey('combine-pick-${q3.id}')));
    await tester.tap(find.byKey(ValueKey('combine-pick-${q2.id}')));
    // The result comes in with the panel open: it can go ahead.
    c.recordResult('h-${q2.id}', Outcome.whiteWin);
    await tester.pumpAndSettle();
    expect(preview(tester), startsWith('The 4 players of'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    expect(places(), before);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byType(CombinePanel), findsNothing);
    expect(c.event!.sections.where((s) => s.players.length == 8), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('prizes left behind are named, and only when there are any', (
    tester,
  ) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2] = c.event!.sections;
    c.change(
      'Prizes',
      c.event!.copy(
        sections: [
          q1.copy(
            prizes: PrizeTable(
              list: [
                Prize(id: 'a', cents: 3000),
                Prize(id: 'b', place: 2, cents: 2000),
              ],
            ),
          ),
          q2,
        ],
      ),
    );
    await mountWorkspace(tester, c);
    await tabMenu(tester, q1.id, 'Combine sections…');
    expect(
      preview(tester),
      contains("${q1.name}'s prizes (\$50) are not carried over."),
    );
    await tester.tap(find.byKey(ValueKey('combine-into-${q1.id}')));
    await tester.pumpAndSettle();
    expect(preview(tester), isNot(contains('prizes')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a section with too few players leads straight to Combine', (
    tester,
  ) async {
    final c = fixture(count: 12, format: Format.swiss);
    addTearDown(c.dispose);
    final [q1, q2, q3] = c.event!.sections;
    c.change(
      'Five rounds for four players',
      c.event!.copy(
        sections: [q1, q2.copy(plannedRounds: 5), q3.copy(plannedRounds: 5)],
      ),
    );
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await tester.tap(find.byKey(const ValueKey('page-results')));
    await tester.pumpAndSettle();
    final offer = find.byKey(const ValueKey('post-combine'));
    List<bool> ticked() => [
      for (final s in [q1, q2, q3])
        tester
            .widget<PlainCheckRow>(find.byKey(ValueKey('combine-pick-${s.id}')))
            .value,
    ];
    // On All sections both are named, and both are ticked.
    expect(find.text('Combine sections…'), findsOneWidget);
    expect(
      find.text('${q2.name} and ${q3.name} have too few players.'),
      findsOneWidget,
    );
    await tester.tap(offer);
    await tester.pumpAndSettle();
    expect(ticked(), [false, true, true]);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(c.event!.sections.map((s) => s.players.length), [4, 8]);
    // Still on All sections, with nothing left to caution.
    expect(find.byKey(const ValueKey('section-menu-all')), findsOneWidget);
    expect(offer, findsNothing);
    c.undo();
    await tester.pumpAndSettle();

    await pickTab(tester, q2.id);
    expect(find.text('Combine ${q2.name}…'), findsOneWidget);
    await tester.tap(offer);
    await tester.pumpAndSettle();
    expect(ticked(), [false, true, false]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // And from the Sections menu, whatever is chosen.
    await pickTab(tester, 'all');
    await tester.tap(find.byKey(const ValueKey('sections-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('combine-sections')));
    await tester.pumpAndSettle();
    expect(ticked(), [false, false, false]);
    await tester.pumpWidget(const SizedBox());
  });
}

/// Pairing never works out.
class _Unpairable extends TournamentController {
  _Unpairable(super.repository);
  @override
  Future<PairingBatch> runProposal(
    Event snapshot,
    String? sectionId,
    bool onlyReady,
  ) async => PairingBatch(snapshot.revision, const {}, {
    sectionId!: 'No pairing exists.',
  });
}
