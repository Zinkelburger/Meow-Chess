import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:path/path.dart' as p;

import '../support.dart';
import 'workspace_host.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('meow-ruling-'));
  tearDown(() => directory.deleteSync(recursive: true));

  testWidgets('a half-typed ruling waits while its panel, or the event, is '
      'closed', (tester) async {
    final path = p.join(directory.path, 'event.meow');
    var c = fixture(path: path, format: Format.swiss);
    Finder key(String value) => find.byKey(ValueKey(value));
    String text(String field) =>
        tester.widget<TextField>(key(field)).controller!.text;
    await mountWorkspace(tester, c, path: path);
    await tester.tap(key('rulings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not logged yet'), findsNothing);
    await tester.enterText(key('ruling-player'), 'Player 03');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Player 03').last);
    await tester.pumpAndSettle();
    final log = tester.getRect(key('log-ruling'));
    await tester.enterText(key('ruling-text'), 'Phone rang on board 2');
    await tester.enterText(key('ruling-round'), '2');
    await chooseOption(tester, key('ruling-section'), 'Quad 1');
    expect(tester.getRect(key('log-ruling')), log);

    // Another panel takes its place, then the event is opened again.
    await tester.tap(key('event-details'));
    await tester.pumpAndSettle();
    expect(key('ruling-text'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    c = TournamentController(SqliteEventRepository(path));
    addTearDown(c.dispose);
    expect(c.event!.rulings, isEmpty);
    await mountWorkspace(tester, c, path: path);
    await tester.tap(key('rulings'));
    await tester.pumpAndSettle();
    expect(text('ruling-text'), 'Phone rang on board 2');
    expect(text('ruling-round'), '2');
    expect(find.text('Not logged yet · kept as a draft'), findsOneWidget);

    await tester.tap(key('log-ruling'));
    await tester.pumpAndSettle();
    final entry = c.event!.rulings.single;
    expect(entry['text'], 'Phone rang on board 2');
    expect(entry['round'], 2);
    expect(entry['players'], ['p3']);
    expect(entry['section'], c.event!.sections.first.id);
    expect(text('ruling-text'), isEmpty);
    expect(find.text('Not logged yet · kept as a draft'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
