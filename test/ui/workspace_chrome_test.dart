// The strips at the top of the workspace: the event name, the page tabs and
// the tools share one bar, and the page's next step stands beside the section
// tabs. Drawn with the app's own font, because what fits depends on it.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/theme.dart';

import '../support.dart';
import 'workspace_host.dart';

const longName = 'Greater Boston Fall Scholastic Championship and Open 2026';
const pages = ['page-players', 'page-results', 'page-reports'];
const tools = [
  'rulings',
  'check-event',
  'scoreboard',
  'help',
  'keyboard-help',
  'undo',
  'redo',
  'close-event',
];

Finder k(String key) => find.byKey(ValueKey(key));

/// [names] as Swiss sections of [each] players, four rounds each.
TournamentController swiss(
  List<String> names, {
  int each = 6,
  String event = 'Club Open',
}) {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create(event);
  c.importPlayers([
    for (var i = 0; i < names.length * each; i++)
      Player(
        id: 'p$i',
        name: 'Player ${'$i'.padLeft(2, '0')}',
        rating: 2000 - i * 17,
        memberId: '${12000000 + i}',
      ),
  ]);
  c.change(
    'Sections',
    c.event!.copy(
      sections: [
        for (final (n, name) in names.indexed)
          Section(
            id: 's$n',
            name: name,
            format: Format.swiss,
            plannedRounds: 4,
            boardStart: 1 + 20 * n,
            players: [for (var i = 0; i < each; i++) 'p${n * each + i}'],
          ),
      ],
    ),
  );
  return c;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final loader = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await loader.load();
  });

  Rect at(WidgetTester tester, String key) => tester.getRect(k(key));

  Future<void> page(WidgetTester tester, String key) async {
    await tester.tap(k(key));
    await tester.pumpAndSettle();
  }

  bool said(String key, String word) =>
      find
          .descendant(of: k(key), matching: find.text(word))
          .evaluate()
          .length ==
      1;

  for (final (size, scale, words, close, oneLine) in [
    (const Size(1920, 1080), 1.0, true, true, true),
    (const Size(1366, 768), 1.0, true, true, true),
    (const Size(1200, 768), 1.0, false, true, true),
    (const Size(1000, 700), 1.0, false, false, true),
    (const Size(960, 540), 1.0, false, false, true),
    (const Size(1366, 768), 1.5, false, false, true),
    (const Size(1000, 700), 1.5, false, false, false),
    (const Size(960, 540), 2.0, false, false, false),
  ]) {
    testWidgets('the top bar holds everything, whole and apart, at '
        '${size.width.toInt()} wide and ${scale}x', (tester) async {
      final c = swiss(['Open'], event: longName);
      addTearDown(c.dispose);
      await mountWorkspace(tester, c, size: size, scale: scale);
      expect(tester.takeException(), isNull);
      final all = {
        for (final key in ['event-details', ...pages, ...tools])
          key: at(tester, key),
      };
      final window = Offset.zero & size;
      for (final MapEntry(:key, :value) in all.entries) {
        expect(window.expandToInclude(value), window, reason: key);
        for (final other in all.entries) {
          if (other.key == key) continue;
          expect(value.overlaps(other.value), isFalse, reason: '$key $other');
        }
      }
      // The whole name shows, on two lines at most.
      final name = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.descendant(
            of: k('event-details'),
            matching: find.text(longName),
          ),
          matching: find.byType(RichText),
        ),
      );
      expect(name.didExceedMaxLines, isFalse);
      expect(said('rulings', 'Rulings'), words);
      expect(said('check-event', 'Check event'), words);
      expect(said('scoreboard', 'Scoreboard'), words);
      expect(said('close-event', 'Close event'), close);
      expect(
        (at(tester, 'page-players').center.dy -
                    at(tester, 'event-details').center.dy)
                .abs() <
            1,
        oneLine,
      );
      expect(at(tester, 'close-event').right, size.width - pageGutter);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the page tabs stay where they are while the event is open', (
    tester,
  ) async {
    final c = swiss(['Open', 'Reserve']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    List<Rect> tabs() => [for (final key in pages) at(tester, key)];
    final before = tabs(), strip = at(tester, 'section-tabs');
    c.change('Rename', c.event!.copy(name: longName));
    await tester.pumpAndSettle();
    expect(tabs(), before);
    expect(at(tester, 'section-tabs'), strip);
    for (final key in ['help', 'rulings', 'check-event']) {
      await page(tester, key);
      expect(tabs(), before, reason: key);
    }
    for (final key in pages.reversed) {
      await page(tester, key);
      expect(tabs(), before, reason: key);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a name too long even for two lines is whole in its tooltip', (
    tester,
  ) async {
    final name = List.filled(4, 'Championship of the Commonwealth').join(' ');
    final c = swiss(['Open'], event: name);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1000, 700));
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('$name\nEvent details'), findsOneWidget);
    expect(
      at(tester, 'event-details').right,
      lessThan(at(tester, 'page-players').left),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page tab says which page is shown, and Close event is named '
      'once', (tester) async {
    final semantics = tester.ensureSemantics();
    final c = swiss(['Open']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await page(tester, 'page-results');
    for (final key in pages) {
      expect(
        tester.getSemantics(k(key)),
        isSemantics(isButton: true, isSelected: key == 'page-results'),
        reason: key,
      );
    }
    expect(
      tester.getSemantics(k('close-event')),
      isSemantics(label: 'Close event', tooltip: '', isButton: true),
    );
    // A word shorter than what the tool is keeps the whole of it at hand.
    expect(find.byTooltip('Rulings, penalties and appeals'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testWidgets('Tab goes from the name to the pages, then the tools, then the '
      'section tabs, the next step and Sections', (tester) async {
    final c = swiss(['Open']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await page(tester, 'page-results');
    final order = [
      'event-details',
      ...pages,
      'rulings',
      'close-event',
      'section-chip-all',
      'section-chip-s0',
      'pair-next-round',
      'sections-menu',
    ];
    await tabTo(tester, k(order.first));
    final seen = <String>[order.first];
    for (var i = 0; i < 40 && seen.last != order.last; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      FocusManager.instance.primaryFocus!.context!.visitAncestorElements((e) {
        if (e.widget.key case ValueKey<String>(
          :final value,
        ) when order.contains(value)) {
          seen.add(value);
          return false;
        }
        return true;
      });
    }
    expect(seen, order);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, ownLine) in [
    (const Size(1366, 768), false),
    (const Size(1000, 700), true),
  ]) {
    testWidgets('the next step comes, changes and goes at '
        '${size.width.toInt()} wide without moving a tab', (tester) async {
      final c = swiss(['Open', 'Reserve', 'Championship Invitational']);
      addTearDown(c.dispose);
      await mountWorkspace(tester, c, size: size);
      await page(tester, 'page-results');
      await pickTab(tester, 's0');
      expect(k('page-action-line'), ownLine ? findsOneWidget : findsNothing);
      Map<String, Rect> places() => {
        for (final key in [
          'section-tabs',
          'section-chip-all',
          'section-chip-s0',
          'section-chip-s1',
          'section-chip-s2',
          'sections-menu',
          ownLine ? 'page-action-line' : 'page-action',
        ])
          key: at(tester, key),
        // Its own words change length; where it starts does not.
        'round-line': at(tester, 'round-line').topLeft & Size.zero,
      };
      final before = places();
      void still(String when) {
        expect(places(), before, reason: when);
        expect(tester.takeException(), isNull, reason: when);
      }

      // Ready to pair: blue, right before Sections in its corner, or at the
      // page's edge on a line of its own.
      expect(at(tester, 'sections-menu').right, size.width - pageGutter);
      final stepEnd = ownLine
          ? size.width - pageGutter
          : at(tester, 'sections-menu').left - 12;
      expect(tester.widget<FilledButton>(k('pair-next-round')).enabled, isTrue);
      expect(at(tester, 'pair-next-round').right, stepEnd);
      if (!ownLine) {
        expect(
          at(
            tester,
            'section-tabs',
          ).expandToInclude(at(tester, 'pair-next-round')),
          at(tester, 'section-tabs'),
        );
      }
      for (var round = 1; round <= 4; round++) {
        c.post((await tester.runAsync(() => c.propose()))!);
        await tester.pumpAndSettle();
        // Held back: nothing blue, and why.
        expect(k('pair-next-round'), findsNothing);
        expect(k('post-blocked'), findsOneWidget);
        still('round $round paired');
        for (final s in c.event!.sections) {
          for (final g in s.rounds.last.games) {
            c.recordResult(g.id, Outcome.draw);
          }
          await tester.pumpAndSettle();
          still('round $round of ${s.name} in');
        }
      }
      // Every round played: Finish & export is the one next step.
      final finish = find.widgetWithText(FilledButton, 'Finish & export');
      expect(finish, findsOneWidget);
      expect(find.text('All rounds played'), findsOneWidget);
      expect(tester.getRect(finish).right, stepEnd);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('four sections are whole beside the next step on a laptop', (
    tester,
  ) async {
    final c = swiss(['Open', 'U1800', 'U1500', 'U1200']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    await page(tester, 'page-results');
    final chip = at(tester, 'section-chip-s3');
    expect(chip.right, lessThan(at(tester, 'page-action').left));
    // The menu button of the chosen tab stands in the room it has, beside the
    // name and above the words under it.
    await pickTab(tester, 's3');
    expect(at(tester, 'section-chip-s3'), chip);
    final menu = at(tester, 'section-menu-s3');
    Rect words(String text) => tester.getRect(
      find.descendant(of: k('section-chip-s3'), matching: find.text(text)),
    );
    expect(menu.overlaps(words('U1200')), isFalse);
    expect(menu.center.dy, closeTo(words('U1200').center.dy, 1));
    expect(chip.expandToInclude(menu), chip);
    c.post((await tester.runAsync(() => c.propose()))!);
    await tester.pumpAndSettle();
    expect(at(tester, 'section-chip-s3'), chip);
    expect(
      words('Round 1 · 3 missing').right,
      lessThan(at(tester, 'page-action').left),
    );
    await tester.pumpWidget(const SizedBox());
  });

  group('Create pairings on Players', () {
    testWidgets('comes when round 1 can be paired and moves nothing', (
      tester,
    ) async {
      final c = swiss(['Open', 'U1800', 'U1500']);
      addTearDown(c.dispose);
      await mountWorkspace(tester, c, size: const Size(1366, 768));
      Map<String, Rect> places() => {
        for (final key in [
          'section-tabs',
          'section-chip-all',
          for (var n = 0; n < 3; n++) 'section-chip-s$n',
          'set-up-sections',
          'new-section',
          'player-search',
          'player-column-header',
        ])
          key: at(tester, key),
      };
      final before = places();
      final button = at(tester, 'pair-next-round');
      expect(button.right, at(tester, 'set-up-sections').left - 12);
      expect(button.left, greaterThan(at(tester, 'section-chip-s2').right));
      // A section without its rounds cannot be paired, and nothing is said
      // of it here: Set up is beside it.
      final ready = c.event!;
      c.change(
        'Rounds not set',
        ready.copy(
          sections: [for (final s in ready.sections) s.copy(roundsUnset: true)],
        ),
      );
      await tester.pumpAndSettle();
      expect(k('pair-next-round'), findsNothing);
      expect(places(), before);
      c.undo();
      await tester.pumpAndSettle();
      expect(at(tester, 'pair-next-round'), button);
      expect(places(), before);
      // The form's own button is the one blue button of its panel.
      await tester.tap(k('new-section'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: k('new-section-panel'),
          matching: find.byType(FilledButton),
        ),
        findsOneWidget,
      );
      expect(places(), before);
      // Paired, the next round is Pairings' business.
      c.post((await tester.runAsync(() => c.propose()))!);
      await tester.pumpAndSettle();
      expect(k('pair-next-round'), findsNothing);
      expect(places(), before);
      for (final g in c.event!.games.toList()) {
        c.recordResult(g.id, Outcome.draw);
      }
      await tester.pumpAndSettle();
      expect(k('pair-next-round'), findsNothing);
      expect(places(), before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pairs the section shown and goes to Pairings', (tester) async {
      final c = swiss(['Open', 'U1800']);
      addTearDown(c.dispose);
      await mountWorkspace(tester, c, size: const Size(1366, 768));
      await pickTab(tester, 's1');
      await tester.tap(k('pair-next-round'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      final [open, under] = c.event!.sections;
      expect((open.rounds.length, under.rounds.length), (0, 1));
      expect(k('game-${under.rounds.single.games.first.id}'), findsOneWidget);
      expect(k('player-tools'), findsNothing);
      // Back on Players the other section is still to be paired, and what
      // the first waits for leads to its boards.
      await page(tester, 'page-players');
      expect(k('pair-next-round'), findsNothing);
      await pickTab(tester, 'all');
      expect(k('pair-next-round'), findsOneWidget);
      await tester.tap(k('show-missing'));
      await tester.pumpAndSettle();
      expect(k('player-tools'), findsNothing);
      expect(k('game-${under.rounds.single.games.first.id}'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('gives way to the tabs where they need the room', (
      tester,
    ) async {
      final c = swiss(['Open', 'U1800', 'U1500', 'U1200']);
      addTearDown(c.dispose);
      await mountWorkspace(tester, c, size: const Size(1366, 768));
      expect(k('pair-next-round'), findsNothing);
      expect(
        at(tester, 'section-chip-s3').right,
        lessThan(at(tester, 'set-up-sections').left),
      );
      await page(tester, 'page-results');
      expect(k('pair-next-round'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('one section on Players has its tick box in the column heads', (
    tester,
  ) async {
    final c = swiss(['Open', 'U1800']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    Finder all(String name) => find.byWidgetPredicate(
      (w) =>
          w is PlainCheckbox &&
          w.label == 'Select all visible players in $name',
    );
    final heads = at(tester, 'player-column-header');
    expect(all('Open'), findsOneWidget);
    expect(all('U1800'), findsOneWidget);
    expect(
      find.descendant(of: k('player-column-header'), matching: all('Open')),
      findsNothing,
    );
    await pickTab(tester, 's0');
    expect(at(tester, 'player-column-header'), heads);
    // The players start right under the heads.
    expect(at(tester, 'player-p0').top, heads.bottom);
    final box = find.descendant(
      of: k('player-column-header'),
      matching: all('Open'),
    );
    expect(
      tester.getRect(box).left,
      tester
          .getRect(
            find.descendant(
              of: k('player-p0'),
              matching: find.byType(PlainCheckbox),
            ),
          )
          .left,
    );
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(find.text('6 players selected'), findsOneWidget);
    expect(at(tester, 'player-p0').top, heads.bottom);
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(find.text('6 players selected'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty event starts at one place in one style on both pages', (
    tester,
  ) async {
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('Club Open');
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    (Offset, TextStyle?) title(String words) => (
      tester.getTopLeft(find.text(words)),
      tester.widget<Text>(find.text(words)).style,
    );
    final players = title('Add your players');
    await page(tester, 'page-results');
    expect(title('No players yet'), players);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quads keep a place for Finish & export from the start', (
    tester,
  ) async {
    final c = fixture(count: 24);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1000, 700));
    await page(tester, 'page-results');
    final tabs = at(tester, 'section-tabs'),
        menu = at(tester, 'sections-menu'),
        place = at(tester, 'page-action');
    expect(menu.right, 1000 - pageGutter);
    for (var round = 1; round <= 3; round++) {
      c.post((await tester.runAsync(() => c.propose()))!);
      for (final g in c.event!.games.toList()) {
        if (!g.outcome.resolved) c.recordResult(g.id, Outcome.draw);
      }
    }
    await tester.pumpAndSettle();
    final finish = find.widgetWithText(FilledButton, 'Finish & export');
    expect(finish, findsOneWidget);
    expect(place.expandToInclude(tester.getRect(finish)), place);
    expect(at(tester, 'section-tabs'), tabs);
    expect(at(tester, 'sections-menu'), menu);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an open tool is marked in the colour of every other choice', (
    tester,
  ) async {
    final c = swiss(['Open']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    final step = meowTheme(Brightness.light).colorScheme.surfaceContainerHigh;
    for (final tool in ['check-event', 'event-details']) {
      await tester.tap(k(tool));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ButtonStyleButton>(k(tool))
            .style!
            .backgroundColor!
            .resolve({}),
        step,
        reason: tool,
      );
    }
  });

  testWidgets('no line stands in the strip while there are no sections', (
    tester,
  ) async {
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('Club Open');
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    await tester.tap(k('page-results'));
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(k('page-action')).decoration, isNull);
  });

  testWidgets('Set up, New section and Edit quad pairings are named on '
      'Players and one named button away on Pairings', (tester) async {
    final c = fixture(count: 8);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    const names = ['Set up', 'New section', 'Edit quad pairings'];
    for (final name in names) {
      expect(find.widgetWithText(OutlinedButton, name), findsOneWidget);
    }
    await page(tester, 'page-results');
    for (final name in names) {
      expect(find.text(name), findsNothing);
    }
    for (final (key, panel) in [
      ('edit-quad-pairings', find.byKey(const ValueKey('save-quad-pairings'))),
      ('new-section', find.byKey(const ValueKey('new-section-panel'))),
      ('set-up-sections', find.byKey(const ValueKey('set-up'))),
    ]) {
      await page(tester, 'page-results');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Sections'));
      await tester.pump();
      for (final name in names) {
        expect(find.widgetWithText(MenuItemButton, name), findsOneWidget);
      }
      await tester.tap(k(key));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget, reason: key);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one page edge, and one line for the words inside it', (
    tester,
  ) async {
    final c = swiss(['Open']);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1366, 768));
    double left(String key, String words) => tester
        .getRect(find.descendant(of: k(key), matching: find.text(words)))
        .left;
    expect(left('event-details', 'Club Open'), pageGutter + 12);
    expect(left('section-chip-all', 'All sections'), pageGutter + 12);
    expect(at(tester, 'close-event').right, 1366 - pageGutter);
    expect(at(tester, 'new-section').right, 1366 - pageGutter);
    await page(tester, 'page-results');
    // The crosstable is the left of the two tables beside each other.
    expect(k('pairings-split'), findsOneWidget);
    expect(at(tester, 'player-column-header').left, pageGutter);
    expect(at(tester, 'player-search').left, pageGutter);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Sections menu reaches every section, with how far each has '
      'got', (tester) async {
    final c = fixture(count: 40);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, size: const Size(1000, 700));
    await tester.tap(find.text('Pairings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sections-menu')));
    await tester.pumpAndSettle();
    for (final s in c.event!.sections) {
      expect(find.byKey(ValueKey('sections-menu-${s.id}')), findsOneWidget);
    }
    final last = c.event!.sections.last;
    final item = find.byKey(ValueKey('sections-menu-${last.id}'));
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(item, findsNothing);
    final chip = find.byKey(ValueKey('section-chip-${last.id}'));
    expect(chip.hitTestable(), findsOneWidget, reason: 'its tab is in view');
    await tester.pumpWidget(const SizedBox());
  });
}
