import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/event_repository.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/application/tournament_controller_core.dart'
    show backupFileStem, debugComputer;
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:path/path.dart' as p;

import '../support.dart';

/// An event file on a drive that has just been pulled out.
class _DriveGone extends SqliteEventRepository {
  _DriveGone() : super(':memory:');
  bool gone = false;

  @override
  Event commit(
    Event next, {
    required int expectedRevision,
    required String action,
  }) => gone
      ? throw const EventFileUnreachable()
      : super.commit(next, expectedRevision: expectedRevision, action: action);

  @override
  EventFileProblem? checkFile() => gone ? EventFileProblem.unreachable : null;
}

/// An event file on a computer where [drive] is behind every folder.
class _Drives extends SqliteEventRepository {
  _Drives() : super(':memory:');
  String drive = 'stick';

  @override
  String? driveOf(String folder) =>
      Directory(folder).existsSync() ? drive : null;
}

void main() {
  late Directory directory, backups;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('meow-backup-settings-');
    backups = Directory(p.join(directory.path, 'backups'))..createSync();
    debugComputer = 'laptop';
  });
  tearDown(() {
    debugComputer = null;
    directory.deleteSync(recursive: true);
  });

  List<String> copies() =>
      [for (final file in backups.listSync()) p.basename(file.path)]..sort();

  test('choosing a backup folder is not a step in the history', () {
    final c = fixture();
    addTearDown(c.dispose);
    final nodes = c.graph.nodes.length, undo = c.undoLabel;
    c.change('Set backup folder', c.event!.copy(backupFolder: backups.path));
    expect(c.event!.backupFolder, backups.path);
    expect(c.graph.nodes.length, nodes);
    expect(c.undoLabel, undo);
    // Still logged, and still a save.
    expect(c.repository.history().first['action'], 'Set backup folder');
    expect(c.repository.load()!.backupFolder, backups.path);
  });

  test('undo, redo and restore leave the backup folder and record alone', () {
    final c = fixture();
    addTearDown(c.dispose);
    final start = c.graph.head!;
    c.change('Rename', c.event!.copy(name: 'Before the folder'));
    c.change('Set backup folder', c.event!.copy(backupFolder: backups.path));
    c.secondaryBackup();
    final record = c.repository.readPreference('lastBackup');
    expect(record, isNotNull);
    c.change('Rename', c.event!.copy(name: 'After the folder'));
    c.undo();
    c.undo();
    expect(c.event!.name, 'Saturday Quads');
    expect(c.event!.backupFolder, backups.path);
    c.redo();
    expect(c.event!.backupFolder, backups.path);
    c.restore(start, acceptLosses: true);
    expect(c.event!.backupFolder, backups.path);
    expect(c.repository.load()!.backupFolder, backups.path);
    expect(c.repository.readPreference('lastBackup'), record);
    // Stopping backups is not undone by going back either.
    c.change('Stop folder backups', c.event!.copy(backupFolder: ''));
    c.redo();
    expect(c.event!.backupFolder, isEmpty);
  });

  test('copies are named for the event and never collide', () {
    final c = fixture();
    addTearDown(c.dispose);
    c.change(
      'Set up',
      c.event!.copy(
        name: 'Spring Open: Día 1 / "Final"?',
        backupFolder: backups.path,
      ),
    );
    c.secondaryBackup();
    c.secondaryBackup();
    c.secondaryBackup();
    expect(c.backupWarning, isNull);
    final names = copies();
    expect(names, hasLength(3));
    for (final name in names) {
      expect(
        name,
        startsWith('spring-open-dia-1-final-r${c.event!.revision}-'),
      );
      // Letters, digits, hyphens and one dot: valid on every file system.
      expect(
        RegExp(r'^[a-z0-9-]+\.meow$').hasMatch(name),
        isTrue,
        reason: name,
      );
    }
    expect(backupFileStem('李小龙杯'), 'event');
    expect(backupFileStem('CON'), 'con');
    expect(backupFileStem('  ...  '), 'event');
    expect(backupFileStem('x' * 200).length, 40);
  });

  test('a folder chosen on another computer is not used on this one', () {
    final path = p.join(directory.path, 'event.meow');
    var c = fixture(path: path);
    c.change('Set backup folder', c.event!.copy(backupFolder: backups.path));
    c.secondaryBackup();
    final record = c.repository.readPreference('lastBackup');
    expect(copies(), hasLength(1));
    c.dispose();

    // The file is carried to the second laptop.
    debugComputer = 'second laptop';
    c = TournamentController(SqliteEventRepository(path));
    expect(c.event!.backupFolder, isEmpty);
    expect(c.backupWarning, contains('chosen on another computer'));
    expect(c.backupWarning, contains(backups.path));
    expect(c.repository.readPreference('lastBackup'), isNull);
    c.secondaryBackup();
    expect(copies(), hasLength(1));
    final theirs = Directory(p.join(directory.path, 'theirs'))..createSync();
    c.change('Set backup folder', c.event!.copy(backupFolder: theirs.path));
    c.secondaryBackup();
    expect(theirs.listSync(), hasLength(1));
    c.dispose();

    // And back: the first laptop's folder and last copy are its own again.
    debugComputer = 'laptop';
    c = TournamentController(SqliteEventRepository(path));
    addTearDown(c.dispose);
    expect(c.event!.backupFolder, backups.path);
    expect(c.backupWarning, isNull);
    expect(c.repository.readPreference('lastBackup'), record);
    c.secondaryBackup();
    expect(copies(), hasLength(2));
    expect(theirs.listSync(), hasLength(1));
  });

  test('a path that is not a folder here is never written to', () {
    final path = p.join(directory.path, 'event.meow');
    final foreign = Platform.isWindows
        ? '/home/td/backups'
        : r'C:\Users\TD\Backups';
    // Saved before backups were tied to a computer, on the other system.
    final repository = SqliteEventRepository(path);
    final made = repository.commit(
      Event(
        id: 'e',
        name: 'Carried',
        date: '2026-11-10',
        backupFolder: foreign,
      ),
      expectedRevision: 0,
      action: 'Create event',
    );
    repository.writePreference(
      'lastBackup',
      '${made.revision}|$foreign/x|2026',
    );
    repository.close();
    final before = Directory.current.listSync().length;
    final c = TournamentController(SqliteEventRepository(path));
    addTearDown(c.dispose);
    expect(c.event!.backupFolder, isEmpty);
    expect(c.backupWarning, contains('another computer'));
    expect(c.repository.readPreference('lastBackup'), isNull);
    c.secondaryBackup();
    expect(Directory.current.listSync().length, before);
    // Nor through the repository, should a relative name ever reach it.
    expect(
      () => c.repository.backup('relative.meow'),
      throwsA(isA<TournamentException>()),
    );
    expect(File('relative.meow').existsSync(), isFalse);
  });

  test('posting several sections together makes one backup of them all', () {
    final c = fixture();
    addTearDown(c.dispose);
    c.change('Set backup folder', c.event!.copy(backupFolder: backups.path));
    final sections = c.event!.sections;
    expect(sections, hasLength(2));
    c.post(
      PairingBatch(c.event!.revision, {
        for (final s in sections)
          s.id: Round(
            number: 1,
            games: [
              for (var i = 0; i < 4; i += 2)
                Game(
                  id: '${s.id}-$i',
                  white: s.players[i],
                  black: s.players[i + 1],
                  board: s.boardStart + i ~/ 2,
                ),
            ],
          ),
      }, const {}),
    );
    final copy = SqliteEventRepository(p.join(backups.path, copies().single));
    addTearDown(copy.close);
    expect(copy.load()!.sections.map((s) => s.rounds.length), everyElement(1));
  });

  group('during a round', () {
    late TournamentController c;
    setUp(() async {
      c = TournamentController(
        SqliteEventRepository(p.join(directory.path, 'event.meow')),
      )..create('Saturday Swiss');
      c.importPlayers([
        for (var i = 0; i < 8; i++)
          Player(id: 'p$i', name: 'Player $i', rating: 2000 - i * 50),
      ]);
      c.addSection('Open', Format.swiss, 3);
      c.change('Set backup folder', c.event!.copy(backupFolder: backups.path));
      c.post(await c.propose());
      expect(copies(), hasLength(1));
    });

    Event latest() {
      final names = [
        for (final name in copies())
          (int.parse(RegExp(r'-r(\d+)-').firstMatch(name)!.group(1)!), name),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      return SqliteEventRepository.peek(p.join(backups.path, names.last.$2))!;
    }

    test(
      'results reach the backup folder within a minute, in one copy',
      () async {
        final games = c.event!.games.toList();
        c.recordResult(games[0].id, Outcome.whiteWin);
        // As quick as ever: nothing is copied as the result is entered.
        expect(copies(), hasLength(1));
        await c.backupIfDue();
        expect(copies(), hasLength(1), reason: 'a copy was made just now');
        await c.backupIfDue(every: Duration.zero);
        expect(copies(), hasLength(2));
        expect(latest().games.first.outcome, Outcome.whiteWin);
        // Nothing new: no copy.
        await c.backupIfDue(every: Duration.zero);
        expect(copies(), hasLength(2));
        c.recordResult(games[1].id, Outcome.draw);
        await c.backupIfDue(every: Duration.zero);
        expect(copies(), hasLength(2), reason: 'it replaced the one before');
        expect(latest().games.elementAt(1).outcome, Outcome.draw);
        // The round's own copy replaces it too, though it is still being made
        // when the last result comes in.
        c.recordResult(games[2].id, Outcome.blackWin);
        final copying = c.backupIfDue(every: Duration.zero);
        c.recordResult(games[3].id, Outcome.blackWin);
        await copying;
        expect(copies(), hasLength(2));
        expect(latest().encode(), c.event!.encode());
        expect(c.backupWarning, isNull);
        c.dispose();
        expect(copies(), hasLength(2));
      },
    );

    test('closing copies what was entered since, and nothing otherwise', () {
      c.recordResult(c.event!.games.first.id, Outcome.whiteWin);
      final last = c.event!;
      c.dispose();
      expect(copies(), hasLength(2));
      expect(latest().encode(), last.encode());
      TournamentController(
        SqliteEventRepository(p.join(directory.path, 'event.meow')),
      ).dispose();
      expect(copies(), hasLength(2));
    });

    test(
      'a copy that failed is still owed when the event opens again',
      () async {
        final pulled = p.join(directory.path, 'pulled');
        backups.renameSync(pulled);
        c.recordResult(c.event!.games.first.id, Outcome.whiteWin);
        c.dispose();
        c = TournamentController(
          SqliteEventRepository(p.join(directory.path, 'event.meow')),
        );
        addTearDown(c.dispose);
        await c.backupIfDue();
        expect(c.backupWarning, contains('Backup failed'));
        Directory(pulled).renameSync(backups.path);
        await c.backupIfDue(every: Duration.zero);
        expect(c.backupWarning, isNull);
        expect(latest().encode(), c.event!.encode());
      },
    );
  });

  group('a backup folder that has gone', () {
    test('is not made again on this computer, and is used once it is back', () {
      final c = fixture();
      addTearDown(c.dispose);
      final stick = Directory(p.join(directory.path, 'stick'))..createSync();
      final folder = p.join(stick.path, 'chess');
      Directory(folder).createSync();
      c.useBackupFolder(folder);
      expect(c.backupWarning, isNull);
      stick.renameSync(p.join(directory.path, 'pulled out'));
      c.secondaryBackup();
      expect(c.backupWarning, contains('is not there'));
      expect(c.backupWarning, contains('USB'));
      expect(stick.existsSync(), isFalse);
      Directory(p.join(directory.path, 'pulled out')).renameSync(stick.path);
      c.secondaryBackup();
      expect(c.backupWarning, isNull);
      expect(Directory(folder).listSync(), hasLength(2));
    });

    test('is made the first time, when what holds it is there', () {
      final c = fixture();
      addTearDown(c.dispose);
      final folder = p.join(directory.path, 'new');
      c.useBackupFolder(folder);
      expect(c.backupWarning, isNull);
      expect(Directory(folder).listSync(), hasLength(1));
      c.useBackupFolder(p.join(directory.path, 'no stick', 'new'));
      expect(c.backupWarning, contains('is not there'));
      expect(Directory(p.join(directory.path, 'no stick')).existsSync(), false);
    });

    test('leaving an empty folder of its name is told from the drive', () {
      final repository = _Drives();
      final c = TournamentController(repository);
      addTearDown(c.dispose);
      c
        ..create('On a stick')
        ..useBackupFolder(backups.path);
      expect(copies(), hasLength(1));
      for (final file in backups.listSync()) {
        file.deleteSync();
      }
      // Tidied up on the same drive: goes on.
      c.secondaryBackup();
      expect(c.backupWarning, isNull);
      for (final file in backups.listSync()) {
        file.deleteSync();
      }
      repository.drive = 'laptop';
      c.secondaryBackup();
      expect(c.backupWarning, contains('empty folder'));
      expect(copies(), isEmpty);
      // The director says it is the right one after all.
      c.useBackupFolder(backups.path);
      expect(c.backupWarning, isNull);
      expect(copies(), hasLength(1));
    });
  });

  test('a drive that has gone is said plainly and shown until fixed', () {
    final repository = _DriveGone();
    final c = TournamentController(repository);
    addTearDown(c.dispose);
    c.create('On a USB stick');
    var notified = 0;
    c.addListener(() => notified++);
    repository.gone = true;
    expect(
      () => c.change('Rename', c.event!.copy(name: 'Lost?')),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          allOf(contains('can no longer be reached'), contains('save a copy')),
        ),
      ),
    );
    expect(c.event!.name, 'On a USB stick');
    expect(c.fileProblem, EventFileProblem.unreachable);
    expect(c.fileWarning, contains('Changes are not being saved'));
    expect(notified, greaterThan(0));
  });
}
