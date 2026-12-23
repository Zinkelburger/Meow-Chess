// Pairings on a laptop: the boards beside the crosstable with the panel's
// column left free, the boards still to come in standing out, and nothing the
// director needs scrolled away.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/theme.dart';

import 'inter.dart';
import 'workspace_host.dart';

const laptop = Size(1366, 768);

Finder keyed(String key) => find.byKey(ValueKey(key));

Future<TournamentController> event(
  WidgetTester tester, {
  int players = 24,
  int planned = 6,
  int played = 1,
}) async {
  final c = TournamentController(SqliteEventRepository(':memory:'))
    ..create('Club Open');
  addTearDown(c.dispose);
  c.importPlayers([
    for (var i = 0; i < players; i++)
      Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 5),
  ]);
  c.addSection('Open', Format.swiss, planned);
  for (var r = 1; r <= played; r++) {
    c.post((await tester.runAsync(() => c.propose()))!);
    if (r == played) break;
    for (final g in c.event!.sections.single.rounds.last.games) {
      c.recordResult(g.id, Outcome.draw);
    }
  }
  return c;
}

List<Game> boards(TournamentController c) =>
    [...c.event!.sections.single.rounds.last.games]
      ..sort((a, b) => a.board.compareTo(b.board));

Future<void> open(
  WidgetTester tester,
  TournamentController c, {
  Size size = laptop,
}) async {
  await tester.runAsync(loadInter);
  await mountWorkspace(tester, c, size: size);
  await tester.tap(find.text('Pairings').first);
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

BoxDecoration look(WidgetTester tester, String key) =>
    tester
            .widget<Container>(
              find
                  .descendant(of: keyed(key), matching: find.byType(Container))
                  .first,
            )
            .decoration!
        as BoxDecoration;

double contrast(Color a, Color b) {
  final [high, low] = [a.computeLuminance(), b.computeLuminance()]
    ..sort((x, y) => y.compareTo(x));
  return (high + 0.05) / (low + 0.05);
}

void main() {
  testWidgets('the boards sit beside the crosstable, and a panel moves '
      'neither', (tester) async {
    final c = await event(tester);
    await open(tester, c);
    expect(keyed('pairings-split'), findsOneWidget);
    final watched = [
      for (final key in [
        'player-column-header',
        'board-column-header',
        'result-legend',
        'board-search',
        'player-search',
        'change-pairings',
      ])
        keyed(key),
    ];
    List<Rect> places() => [for (final f in watched) tester.getRect(f)];
    final before = places();
    final [cross, sheet, legend, ...] = before;
    expect(cross.right, lessThan(sheet.left));
    expect(cross.top, sheet.top);
    expect(legend.bottom, lessThan(laptop.height));
    // The panel's column stays free.
    expect(sheet.right, lessThanOrEqualTo(laptop.width - 360));
    // One row of tools over each table.
    for (final (search, print) in [
      ('board-search', 'print-round'),
      ('player-search', 'print-standings'),
    ]) {
      expect(
        tester.getCenter(keyed(print)).dy,
        closeTo(tester.getCenter(keyed(search)).dy, 1),
      );
    }
    await tester.tap(keyed('player-p0'));
    await tester.pumpAndSettle();
    expect(keyed('panel-name'), findsOneWidget);
    expect(places(), before);
    // The end of the round is reached with heads and keys where they were.
    final games = boards(c);
    await press(tester, LogicalKeyboardKey.escape);
    await tester.tap(keyed('score-${games.first.id}-w'));
    await tester.pumpAndSettle();
    for (var i = 0; i < games.length - 1; i++) {
      await press(tester, LogicalKeyboardKey.digit1);
    }
    expect(places(), before);
    final last = tester.getRect(keyed('score-${games.last.id}-w'));
    expect(last.bottom, lessThanOrEqualTo(legend.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a crosstable short of room says which rounds it shows and '
      'reaches the others', (tester) async {
    final c = await event(tester, planned: 8, played: 6);
    await open(tester, c);
    String shown() => tester.widget<Text>(keyed('rounds-shown')).data!;
    expect(shown(), 'Rounds 3–6 of 8');
    expect(find.text('R2'), findsNothing);
    expect(find.text('Pts'), findsOneWidget);
    expect(
      tester.getRect(find.text('Pts')).right,
      lessThan(tester.getRect(keyed('player-column-header')).right),
    );
    final earlier = tester.getRect(keyed('rounds-earlier'));
    await tester.tap(keyed('rounds-earlier'));
    await tester.pumpAndSettle();
    expect(shown(), 'Rounds 1–4 of 8');
    expect(tester.getRect(keyed('rounds-earlier')), earlier);
    expect(tester.widget<IconButton>(keyed('rounds-earlier')).onPressed, null);

    // Picking a round for the boards shows it here, and the current round
    // brings the latest back.
    Future<void> pick(String round) async {
      await tester.tap(
        find.descendant(
          of: keyed('round-selector'),
          matching: find.text(round),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pick('2');
    expect(shown(), 'Rounds 2–5 of 8');
    await pick('6');
    expect(shown(), 'Rounds 3–6 of 8');

    // Left from the first round on screen pages back, cursor and all.
    final rounds = c.event!.sections.single.rounds;
    Game of(int round) => rounds[round - 1].games.firstWhere(
      (g) => g.white == 'p0' || g.black == 'p0',
    );
    await tester.tap(keyed('standing-score-${of(3).id}-p0'));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(shown(), 'Rounds 2–5 of 8');
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'standing-${of(2).id}-p0',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('too narrow for two tables, the heads and the keys stay in '
      'sight', (tester) async {
    final c = await event(tester, players: 40);
    const size = Size(1280, 768);
    await open(tester, c, size: size);
    expect(keyed('pairings-stacked'), findsOneWidget);
    final games = boards(c);
    await tester.tap(keyed('score-${games.first.id}-w'));
    await tester.pumpAndSettle();
    final legend = tester.getRect(keyed('result-legend'));
    expect(legend.bottom, lessThanOrEqualTo(size.height));
    for (var i = 0; i < games.length - 1; i++) {
      await press(tester, LogicalKeyboardKey.digit1);
      final head = tester.getRect(keyed('board-column-header'));
      final box = tester.getRect(keyed('score-${games[i + 1].id}-w'));
      expect(tester.getRect(keyed('result-legend')), legend);
      expect(box.top, greaterThanOrEqualTo(head.bottom));
      expect(box.bottom, lessThanOrEqualTo(legend.top));
      expect(
        tester.widget<Text>(keyed('entry-context')).data,
        contains('Board ${games[i + 1].board} '),
      );
    }
    final page = tester.getRect(keyed('pairings-stacked'));
    expect(tester.getRect(keyed('board-column-header')).top, page.top);
    expect(find.text('White').hitTestable(), findsOneWidget);

    // A box half under the heads comes out from under them when clicked;
    // one in plain sight stays where it is.
    final scroll = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: keyed('pairings-stacked'),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final box = keyed('score-${games[8].id}-w');
    final head = tester.getRect(keyed('board-column-header'));
    scroll.jumpTo(scroll.pixels + tester.getRect(box).top - head.bottom + 12);
    await tester.pump();
    final row = tester.getRect(box);
    expect(row.top, lessThan(head.bottom));
    await tester.tapAt(row.bottomCenter - const Offset(0, 4));
    await tester.pumpAndSettle();
    expect(tester.getRect(box).top, closeTo(head.bottom, 1));
    final still = tester.getRect(keyed('score-${games[11].id}-w'));
    await tester.tap(keyed('score-${games[11].id}-w'));
    await tester.pumpAndSettle();
    expect(tester.getRect(keyed('score-${games[11].id}-w')), still);

    // The crosstable's heads take over in their turn, and only while their
    // own rows are on screen.
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(keyed('player-column-header')).top, page.top);
    expect(
      tester.getRect(keyed('board-column-header')).bottom,
      lessThanOrEqualTo(page.top),
    );
    expect(tester.takeException(), isNull);
  });

  test('waiting and entered boxes are told apart in light and dark', () {
    for (final brightness in Brightness.values) {
      final colors = meowTheme(brightness).colorScheme;
      final sheet = colors.surfaceContainerLowest;
      // The waiting frame is an edge to see; the entered board's number and
      // mark are text to read.
      expect(contrast(colors.outline, sheet), greaterThan(3));
      expect(contrast(colors.outline, colors.surface), greaterThan(3));
      expect(contrast(colors.onSurfaceVariant, sheet), greaterThan(4.5));
      expect(contrast(colors.onSurface, sheet), greaterThan(7));
      expect(
        contrast(colors.outline, sheet),
        greaterThan(2 * contrast(colors.outlineVariant, sheet)),
      );
    }
  });

  testWidgets('a missing result stands out in both tables', (tester) async {
    final c = await event(tester, players: 12);
    final [entered, waiting, disputed, ...] = boards(c);
    c.recordResult(entered.id, Outcome.whiteWin);
    c.recordResult(disputed.id, Outcome.disputed);
    await open(tester, c);
    final light = meowTheme(Brightness.light).colorScheme;
    Color frame(String key) => (look(tester, key).border! as Border).top.color;
    for (final (game, player) in [
      (entered, entered.white),
      (waiting, waiting.white),
      (disputed, disputed.white),
    ]) {
      final open = game.id != entered.id;
      for (final key in [
        'score-${game.id}-b',
        'standing-score-${game.id}-$player',
      ]) {
        expect(frame(key), open ? light.outline : light.outlineVariant);
        expect(look(tester, key).color, open ? light.surface : null);
      }
    }
    FontWeight? weight(Game g) => tester
        .widget<Text>(
          find
              .descendant(
                of: keyed('game-${g.id}'),
                matching: find.text('${g.board}'),
              )
              .first,
        )
        .style!
        .fontWeight;
    expect(weight(waiting), FontWeight.w600);
    expect(weight(entered), isNull);
    // An entered box under the cursor is ringed as any other.
    await tester.tap(keyed('score-${entered.id}-b'));
    await tester.pumpAndSettle();
    expect(frame('score-${entered.id}-b'), light.primary);
    expect(frame('score-${waiting.id}-w'), light.outline);
  });

  testWidgets('a short round leaves no blank sheet under the keys', (
    tester,
  ) async {
    final c = await event(tester, players: 6);
    await open(tester, c, size: const Size(1920, 1080));
    final legend = tester.getRect(keyed('result-legend'));
    final sheet = tester.getRect(
      find
          .ancestor(
            of: keyed('result-legend'),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(sheet.bottom - legend.bottom, lessThanOrEqualTo(1));
    expect(sheet.bottom, lessThan(700));
  });

  testWidgets('the tools over the tables are one height and one colour', (
    tester,
  ) async {
    final c = await event(tester, played: 2);
    await open(tester, c, size: const Size(1920, 1080));
    final chip = find.widgetWithText(ChoiceChip, '1');
    for (final (name, control) in [
      ('search', keyed('board-search')),
      ('menu', keyed('change-pairings')),
      ('filter', find.byType(FilterChip)),
      ('round', chip),
      ('order', keyed('crosstable-order')),
    ]) {
      expect(tester.getSize(control).height, closeTo(36, .5), reason: name);
    }
    final white = meowTheme(
      Brightness.light,
    ).colorScheme.surfaceContainerLowest;
    expect(ChipTheme.of(tester.element(chip)).backgroundColor, white);
    expect(
      ChipTheme.of(tester.element(find.byType(FilterChip))).backgroundColor,
      white,
    );
  });

  testWidgets('turning Missing only off keeps the cursor on screen', (
    tester,
  ) async {
    final c = await event(tester, players: 60);
    final games = boards(c);
    for (final g in games.take(25)) {
      c.recordResult(g.id, Outcome.draw);
    }
    await open(tester, c);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Missing only'));
      await tester.pumpAndSettle();
      final box = tester.getRect(keyed('score-${games[25].id}-w'));
      expect(
        box.bottom,
        lessThanOrEqualTo(tester.getRect(keyed('result-legend')).top),
      );
      expect(
        box.top,
        greaterThanOrEqualTo(
          tester.getRect(keyed('board-column-header')).bottom,
        ),
      );
    }
  });

  testWidgets('only a typed result scrolls the boards ahead of the cursor', (
    tester,
  ) async {
    // Low and stacked: the first boards are near the foot of the page.
    final c = await event(tester, players: 40);
    await open(tester, c, size: const Size(1024, 640));
    final games = boards(c);
    final foot = tester.getRect(keyed('result-legend')).top;
    final first = keyed('score-${games.first.id}-w');
    expect(tester.getRect(first).bottom, lessThanOrEqualTo(foot));
    final search = tester.getRect(keyed('board-search'));
    // The arrows bring in one row at a time, and only at the edge.
    var last = 0;
    while (tester.getRect(keyed('score-${games[last + 1].id}-w')).bottom <=
        foot) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      last++;
      expect(tester.getRect(keyed('board-search')), search);
    }
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      tester.getRect(keyed('score-${games[last + 1].id}-w')).bottom,
      closeTo(foot, 1),
    );
    // A typed result shows the boards after the next one as well.
    await press(tester, LogicalKeyboardKey.digit1);
    expect(
      tester.getRect(keyed('score-${games[last + 4].id}-w')).bottom,
      lessThanOrEqualTo(foot + 12),
    );
  });

  testWidgets('a click whose row is gone before it counts does nothing', (
    tester,
  ) async {
    final c = await event(tester);
    await open(tester, c);
    final g = boards(c).first;
    await tester.tap(keyed('round-player-${g.id}-${g.white}'));
    // Still waiting to see whether it is the first of two.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });
}
