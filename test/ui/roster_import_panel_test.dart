import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/roster_import_panel.dart';
import 'package:meow_chess/ui/theme.dart';
import '../support.dart';
import 'inter.dart';

/// Opens the import window over a blank screen; [result] gets its summary.
Future<List<String?>> open(
  WidgetTester tester,
  TournamentController c,
  String source, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  final result = <String?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: meowTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result.add(
              await showRosterImport(
                context,
                controller: c,
                source: source,
                filename: 'roster.csv',
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return result;
}

Finder column(int i) => find.byKey(ValueKey('map-column-$i'));
Finder get importButton => find.byKey(const ValueKey('confirm-roster-import'));
bool enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(importButton).onPressed != null;
String summary(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('import-summary'))).data!;

/// Opens the separator settings, which a detected separator keeps closed.
Future<void> adjust(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('import-change-separator')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadInter);

  testWidgets('small window with large text stays usable', (tester) async {
    tester.view.physicalSize = const Size(960, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final result = await open(
      tester,
      c,
      'Name,Rating,ID\nAda,1500,00123456',
      brightness: Brightness.dark,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(result.single, 'Imported 1 player');
    expect(c.event!.players.last.name, 'Ada');
    expect(c.event!.players.last.memberId, '00123456');
    expect(tester.takeException(), isNull);
  });

  testWidgets('detects the separator, maps columns, imports, then undoes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final before = c.event!.revision;
    final result = await open(
      tester,
      c,
      'Registrant;Seed;Member\n"Lee; Morgan";1600;00123456',
    );
    // A semicolon inside quotes stays in the name.
    expect(find.text('Separated by semicolon ·'), findsOneWidget);
    expect(find.text('Lee; Morgan'), findsOneWidget);
    // Unknown headings read as a player until the TD says otherwise.
    await tester.tap(find.byKey(const ValueKey('import-header')));
    await tester.pumpAndSettle();
    expect(summary(tester), 'Choose the column that holds player names');
    expect(enabled(tester), false);
    await chooseOption(tester, column(0), 'Name');
    await chooseOption(tester, column(1), 'Rating');
    await chooseOption(tester, column(2), 'US Chess ID');
    expect(summary(tester), '1 new player');
    expect(c.event!.revision, before);
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(result.single, 'Imported 1 player');
    expect(find.byType(Dialog), findsNothing);
    expect(c.event!.players.last.name, 'Lee; Morgan');
    expect(c.event!.players.last.rating, 1600);
    expect(c.event!.players.last.memberId, '00123456');
    c.undo();
    expect(c.event!.players.length, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an odd field never keeps a player out; a nameless row is left out',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = fixture(count: 4);
      addTearDown(c.dispose);
      final result = await open(
        tester,
        c,
        'Name,Rating\nAda,1500\nBo,bad\nCy,1500P12\n,1200',
      );
      expect(
        summary(tester),
        '3 new players · 1 imported with a note · '
        '1 row has no name and is left out',
      );
      // Nothing to tick first: the rows that name someone import.
      expect(find.byKey(const ValueKey('import-skip-invalid')), findsNothing);
      expect(enabled(tester), true);
      // What could not be kept is said on the row.
      expect(find.textContaining('Rating'), findsWidgets);
      await tester.tap(find.text('Worth a look (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Ada'), findsNothing);
      expect(find.text('Bo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-roster-import')));
      await tester.pumpAndSettle();
      expect(result.single, contains('Imported 3 players'));
      expect(result.single, contains('Bo'));
      expect(result.single, contains('without a name left out'));
      final added = {for (final p in c.event!.players) p.name: p.rating};
      expect(added['Bo'], 0);
      expect(added['Cy'], 1500);
      expect(c.event!.players.length, 7);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the filter ends where the rows end, and its line keeps its '
      'height without it', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Name,Rating\nAda,1500\nBo,bad');
    final filter = find.byKey(const ValueKey('import-row-filter'));
    expect(
      tester.getRect(filter).right,
      closeTo(tester.getRect(importButton).right, 1),
    );
    final head = tester.getRect(column(0));
    // Without the rating there is nothing left to look at.
    await chooseOption(tester, column(1), 'Don’t import');
    expect(filter, findsNothing);
    expect(tester.getRect(column(0)).topLeft, head.topLeft);
  });

  testWidgets('a two-line status has room above and below in its row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Name,Rating\nAda,1500\nBo,bad');
    final status = find.textContaining('is not a number');
    final list = tester.widget<ListView>(
      find.byKey(const ValueKey('import-rows')),
    );
    expect(tester.getSize(status).height, lessThan(list.itemExtent! - 4));
    // The sideways scrollbar has its own room under the last row.
    expect(list.padding!.resolve(TextDirection.ltr).bottom, 12);
  });

  testWidgets('Cancel changes nothing', (tester) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final result = await open(tester, c, 'Name,Rating\nAda,1500');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result.single, isNull);
    expect(c.event!.players.length, 4);
  });

  testWidgets('a detected separator takes one line until Change', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Name\tRating\nAda\t1500\nBo\t1400');
    final header = find.byKey(const ValueKey('import-header'));
    final at = tester.getRect(header);
    final closed = tester.getRect(column(0)).top;
    expect(find.text('Separated by tab ·'), findsOneWidget);
    for (final key in ['separator-tab', 'import-quote', 'import-merge']) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
    }
    await adjust(tester);
    for (final key in ['separator-tab', 'import-quote', 'import-merge']) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.text('Separated by tab ·'), findsNothing);
    expect(find.text('Detected tab'), findsOneWidget);
    // They open under the line, whose own box stays, and over the rows.
    expect(tester.getRect(header), at);
    expect(tester.getRect(column(0)).top, greaterThan(closed + 60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('any typed separator, and repeated spaces as one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Name~Rating\nAda~1500');
    // Nothing recognisable: one column, read as names.
    expect(find.text('Ada~1500'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('import-other-separator')),
      '~',
    );
    await tester.pumpAndSettle();
    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('Import 1 player'), findsOneWidget);
    // A field belongs to one column: choosing it again moves it.
    await chooseOption(tester, column(1), 'Name');
    expect(
      find.descendant(of: column(0), matching: find.text('Don’t import')),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await open(tester, c, 'Name   Rating\nAda    1500\nBo  1400');
    await tester.tap(find.byKey(const ValueKey('separator-comma')));
    await tester.tap(find.byKey(const ValueKey('separator-space')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('import-merge')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('import-header')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('import-header')));
    await tester.pumpAndSettle();
    expect(find.text('1400'), findsOneWidget);
    expect(summary(tester), '2 new players');
    expect(tester.takeException(), isNull);
  });

  testWidgets('players already in the event are marked and skipped', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final existing = c.event!.players.first;
    await open(
      tester,
      c,
      'Name,ID,Rating\n${existing.name},${existing.memberId},1500\nNew Kid,,900',
    );
    expect(find.text('Already in the event'), findsOneWidget);
    expect(summary(tester), '1 new player · 1 already in the event');
    expect(find.text('Import 1 player'), findsOneWidget);
  });

  testWidgets('a row repeating an earlier row is not "in the event"', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    final result = await open(
      tester,
      c,
      'Name,Rating\nJane Doe,1500\nNew Kid,900\nJane Doe,1500',
    );
    expect(find.text('Already in the event'), findsNothing);
    expect(find.text('Repeats an earlier row'), findsOneWidget);
    expect(summary(tester), '2 new players · 1 repeated in the file');
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(result.single, 'Imported 2 players · 1 repeated in the file');
  });

  testWidgets('changing separators keeps the columns the TD chose', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Ada,,1500\nBo,,1400');
    await chooseOption(tester, column(1), 'Don’t import');
    await chooseOption(tester, column(2), 'Rating');
    await tester.tap(find.byKey(const ValueKey('import-header')));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 new player');
    await adjust(tester);
    await tester.enterText(
      find.byKey(const ValueKey('import-other-separator')),
      '~',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: column(2), matching: find.text('Rating')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column(1), matching: find.text('Don’t import')),
      findsOneWidget,
    );
    expect(summary(tester), '1 new player');
  });

  testWidgets('a detected pipe can be seen and cleared, and stays labelled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Name|Rating\nAda|1500\nBo|1400');
    expect(find.text('Separated by | ·'), findsOneWidget);
    await adjust(tester);
    expect(find.text('Detected |'), findsOneWidget);
    final other = find.byKey(const ValueKey('import-other-separator'));
    expect(tester.widget<TextField>(other).controller!.text, '|');
    expect(find.text('Ada'), findsOneWidget);
    // Clearing Other really stops splitting on the pipe.
    await tester.enterText(other, '');
    await tester.pumpAndSettle();
    expect(find.text('Ada|1500'), findsOneWidget);
    expect(find.text('Detected |'), findsOneWidget);
  });

  testWidgets('a one-column Last, First list is not split on the comma', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = fixture(count: 4);
    addTearDown(c.dispose);
    await open(tester, c, 'Smith, John\nGarcia, Maria\nLee, Ann');
    expect(find.text('Smith, John'), findsOneWidget);
    expect(find.text('Smith'), findsNothing);
    expect(find.text('Separated by comma ·'), findsNothing);
    // Nothing was detected, so the settings show from the start.
    expect(find.byKey(const ValueKey('separator-comma')), findsOneWidget);
  });

  testWidgets('the Section column places entries and can start sections, '
      'undone in one step', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = TournamentController(SqliteEventRepository(':memory:'))
      ..create('November Scholastics');
    addTearDown(c.dispose);
    c.createSections(const [], format: Format.swiss, name: 'Under 1000');
    final result = await open(
      tester,
      c,
      // Byes: a plain round is read; the word none is no note.
      '#,Name,Rating,USCF ID,Section,Byes\n'
      '1,Ada Park,1427,32536779,Championship,\n'
      '2,Ben Cho,742,31625407,U1000,round 1\n'
      '3,Cy Diaz,unr,,Under 500,\n'
      '4,Di Eng,unr,,under 500,none\n',
    );
    expect(tester.takeException(), isNull);
    expect(find.text('New player · Under 1000'), findsOneWidget);
    expect(find.text('New player · Under 500 (new)'), findsNWidgets(2));
    expect(find.text('Championship 1 · Under 500 2'), findsOneWidget);
    // Importing never asks for rounds: that is Set up's question.
    expect(
      find.byKey(const ValueKey('import-new-section-rounds')),
      findsNothing,
    );
    expect(find.text('Starts 2 sections'), findsOneWidget);
    expect(enabled(tester), isTrue);
    await tester.tap(importButton);
    await tester.pumpAndSettle();
    expect(
      result.single,
      'Imported 4 players · half-point byes read for Ben Cho',
    );
    final e = c.event!;
    String sectionOf(String name) =>
        e.sectionOf(e.players.firstWhere((p) => p.name == name).id)!.name;
    expect(sectionOf('Ada Park'), 'Championship');
    expect(sectionOf('Ben Cho'), 'Under 1000');
    expect(sectionOf('Di Eng'), 'Under 500');
    final created = e.sections.firstWhere((s) => s.name == 'Under 500');
    expect(created.roundsUnset, isTrue);
    expect(created.ratingCeiling, 500);
    expect(created.format, Format.swiss);
    expect(e.players.firstWhere((p) => p.name == 'Ben Cho').byes, {1: 1});

    c.undo();
    expect(c.event!.players, isEmpty);
    expect(c.event!.sections.map((s) => s.name), ['Under 1000']);
  });
}
