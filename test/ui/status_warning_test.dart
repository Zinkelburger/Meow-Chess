import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:meow_chess/ui/dialogs.dart';
import 'package:path/path.dart' as p;

import '../support.dart';
import 'inter.dart';
import 'workspace_host.dart';

/// What goes wrong around an event is said in the status bar: nothing on the
/// page moves, and it stays until it is put right.
void main() {
  setUpAll(loadInter);
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('meow-status-'));
  tearDown(() => directory.deleteSync(recursive: true));

  final warning = find.byKey(const ValueKey('status-warning'));
  Finder inWarning(String button) =>
      find.descendant(of: warning, matching: find.text(button));

  /// Where every keyed thing on the page stands.
  Map<Key, Rect> places(WidgetTester tester) {
    final out = <Key, Rect>{};
    final bar = find.byKey(const ValueKey('status-bar')).evaluate().single;
    void visit(Element e) {
      if (e == bar) return;
      final box = e.widget.key is ValueKey ? e.findRenderObject() : null;
      if (box is RenderBox && box.attached && box.hasSize) {
        out[e.widget.key!] = box.localToGlobal(Offset.zero) & box.size;
      }
      e.visitChildren(visit);
    }

    tester.binding.rootElement!.visitChildren(visit);
    return out;
  }

  for (final (size, scale) in [
    (const Size(1366, 768), 1.0),
    (const Size(1000, 700), 1.0),
    (const Size(1000, 700), 1.5),
  ]) {
    testWidgets('a failed backup and a moved file move nothing at '
        '${size.width.toInt()} wide and ${scale}x text', (tester) async {
      final path = p.join(directory.path, 'event.meow');
      final stick = Directory(p.join(directory.path, 'usb', 'copies'))
        ..createSync(recursive: true);
      final c = fixture(path: path, format: Format.swiss);
      addTearDown(c.dispose);
      c.useBackupFolder(stick.path);
      c.post((await tester.runAsync(() => c.propose()))!);
      await mountWorkspace(tester, c, path: path, size: size, scale: scale);
      await tester.tap(find.byKey(const ValueKey('page-results')));
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      final before = places(tester);
      final backup = tester.getTopLeft(
        find.byKey(const ValueKey('status-backup')),
      );

      Directory(
        p.join(directory.path, 'usb'),
      ).renameSync(p.join(directory.path, 'pulled'));
      c.secondaryBackup();
      await tester.pumpAndSettle();
      expect(find.textContaining('Backup failed; '), findsOneWidget);
      expect(inWarning('Retry').hitTestable(), findsOneWidget);
      expect(places(tester), before);
      // It stays, however long it takes.
      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      expect(warning, findsOneWidget);

      // A file that is gone is worse, and leads.
      File(path).renameSync(p.join(directory.path, 'moved.meow'));
      c.checkFile();
      await tester.pumpAndSettle();
      expect(find.textContaining('Event file moved'), findsOneWidget);
      expect(find.text('Not saved'), findsOneWidget);
      expect(find.text('Backup failed'), findsOneWidget);
      expect(inWarning('Save a copy…').hitTestable(), findsOneWidget);
      expect(places(tester), before);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('status-backup'))),
        backup,
      );
      expect(tester.takeException(), isNull);

      File(p.join(directory.path, 'moved.meow')).renameSync(path);
      Directory(
        p.join(directory.path, 'pulled'),
      ).renameSync(p.join(directory.path, 'usb'));
      c.checkFile();
      await tester.pumpAndSettle();
      await tester.tap(inWarning('Retry'));
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(places(tester), before);
      await tester.pumpWidget(const SizedBox());
    }, skip: Platform.isWindows);
  }

  testWidgets('an event reopened on an earlier version says so, with the way '
      'back', (tester) async {
    final path = p.join(directory.path, 'event.meow');
    var c = fixture(path: path, format: Format.swiss);
    c.savePlayer(c.event!.player('p0').copy(notes: 'one'));
    c.savePlayer(c.event!.player('p0').copy(notes: 'two'));
    final latest = c.graph.head!;
    c
      ..undo()
      ..undo()
      ..dispose();

    c = TournamentController(SqliteEventRepository(path));
    addTearDown(c.dispose);
    await mountWorkspace(tester, c, path: path);
    expect(find.text('The event is on an earlier version'), findsOneWidget);
    await tester.tap(find.text('Return to latest'));
    await tester.pumpAndSettle();
    expect(c.graph.head, latest);
    expect(c.event!.player('p0').notes, 'two');
    expect(find.text('The event is on an earlier version'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused change is forgotten once one is saved; a problem with '
      'a file or printer is not', (tester) async {
    final c = fixture(format: Format.swiss);
    addTearDown(c.dispose);
    await mountWorkspace(tester, c);
    final context = tester.element(find.byKey(const ValueKey('status-bar')));
    showFailure(context, const TournamentException('Not that name.'));
    await tester.pumpAndSettle();
    c.checkFile();
    await tester.pumpAndSettle();
    expect(find.text('Not that name.'), findsOneWidget);
    c.savePlayer(c.event!.player('p0').copy(notes: 'one'));
    await tester.pumpAndSettle();
    expect(find.text('Not that name.'), findsNothing);

    showFailure(context, 'The printer did not answer.');
    await tester.pumpAndSettle();
    c.savePlayer(c.event!.player('p0').copy(notes: 'two'));
    await tester.pumpAndSettle();
    expect(find.text('The printer did not answer.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
