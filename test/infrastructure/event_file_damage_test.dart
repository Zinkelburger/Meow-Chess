import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/event_repository.dart';
import 'package:meow_chess/application/failures.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../support.dart';

/// What happens to an event file outside the app: bits that rot, copies
/// dropped over it, crashes at a bad moment. In every case the file is
/// opened as last saved, refused, or opened saying what differs.
void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('meow-damage-'));
  tearDown(() {
    SqliteEventRepository.debugLeaveInRecoveryFile = false;
    directory.deleteSync(recursive: true);
  });

  String at(String name) => p.join(directory.path, name);

  /// A closed event with a round's results in it, and its content.
  Future<Event> played(String path) async {
    final c = fixture(path: path);
    c.post(await c.propose());
    for (final game in c.event!.games.toList()) {
      c.recordResult(game.id, Outcome.whiteWin);
    }
    final event = c.event!;
    c.dispose();
    return event;
  }

  Event opened(String path) {
    final repository = SqliteEventRepository(path);
    try {
      expect(repository.openNotice, isNull);
      return repository.load()!;
    } finally {
      repository.close();
    }
  }

  EventFileDamaged refused(String path) {
    final bytes = File(path).readAsBytesSync();
    Object? error;
    try {
      SqliteEventRepository(path).close();
    } catch (e) {
      error = e;
    }
    expect(error, isA<EventFileDamaged>());
    expect(File(path).readAsBytesSync(), bytes, reason: 'left as it was');
    expect('$error', isNot(contains('Sqlite')));
    return error! as EventFileDamaged;
  }

  group('a damaged file', () {
    test('with one bit flipped so a game vanishes is refused, and the event '
        'is recovered whole from its history', () async {
      final path = at('event.meow');
      final event = await played(path);
      final game = event.games.elementAt(1), section = event.sections.first;
      final bytes = File(path).readAsBytesSync();
      final row = utf8.encode('${game.id}${section.id}');
      var flips = 0;
      for (var i = 0; i + row.length < bytes.length; i++) {
        var same = true;
        for (var n = 0; same && n < row.length; n++) {
          same = bytes[i + n] == row[n];
        }
        if (same) {
          bytes[i + game.id.length + 5] ^= 1;
          flips++;
        }
      }
      expect(flips, 1);
      File(path).writeAsBytesSync(bytes);
      final error = refused(path);
      expect(error.revision, event.revision);
      expect(error.message, contains('revision ${event.revision}'));
      final copy = at('recovered.meow');
      SqliteEventRepository.recover(path, copy);
      expect(File(path).readAsBytesSync(), bytes);
      final c = TournamentController(SqliteEventRepository(copy));
      addTearDown(c.dispose);
      expect(tournamentContent(c.event!), tournamentContent(event));
      // With its history, not only the last state.
      c.undo();
      expect(c.event!.games.last.outcome, Outcome.unreported);
    });

    for (final (what, sql) in [
      ('the event unreadable', "UPDATE event SET data='{'"),
      ('the event missing', 'DELETE FROM event'),
    ]) {
      test('with $what is refused and names the last backup', () async {
        final path = at('event.meow'), backup = at('backup.meow');
        await played(path);
        File(path).copySync(backup);
        sqlite3.open(path)
          ..execute("INSERT INTO preference VALUES('lastBackup',?)", [
            '9|$backup|2026-12-21',
          ])
          ..execute(sql)
          ..close();
        final error = refused(path);
        expect(error.recoverable, isTrue);
        expect(error.message, contains(backup));
        final copy = at('recovered.meow');
        SqliteEventRepository.recover(path, copy);
        expect(
          tournamentContent(opened(copy)),
          tournamentContent(opened(backup)),
        );
      });
    }

    // SQLite finds nothing wrong with these, so the event still opens.
    for (final (what, sql, where) in [
      ('a game deleted', 'DELETE FROM game WHERE rowid=1', 'round 1'),
      (
        'a result changed',
        "UPDATE game SET data=replace(data,'whiteWin','blackWin') WHERE rowid=2",
        'round 1',
      ),
      (
        'a player renamed',
        "UPDATE player SET data=replace(data,'01','07')",
        'the players',
      ),
    ]) {
      test('with $what opens, says where, and can go back', () async {
        final path = at('event.meow');
        final event = await played(path);
        sqlite3.open(path)
          ..execute(sql)
          ..close();
        final c = TournamentController(SqliteEventRepository(path));
        expect(tournamentContent(c.event!), isNot(tournamentContent(event)));
        expect(c.openNotice, contains(where));
        // Where this computer keeps backups does not settle it.
        c.change('Set backup folder', c.event!.copy(backupFolder: at('b')));
        expect(c.canReturnToLastSave, isTrue);
        c.returnToLastSave();
        expect(tournamentContent(c.event!), tournamentContent(event));
        expect(c.openNotice, isNull);
        expect(c.canReturnToLastSave, isFalse);
        c.dispose();
        expect(tournamentContent(opened(path)), tournamentContent(event));
      });
    }

    test('is not suspected over the order of keys in what is stored', () {
      final path = at('event.meow');
      final c = fixture(path: path);
      c.change(
        'Roster',
        c.event!.copy(rosterSource: {'file': 'roster.csv', 'columns': 'all'}),
      );
      c.dispose();
      sqlite3.open(path)
        ..execute(
          r"UPDATE event SET data=json_set(data,'$.rosterSource',"
          'json(\'{"columns":"all","file":"roster.csv"}\'))',
        )
        ..close();
      expect(opened(path).rosterSource.keys, ['columns', 'file']);
    });

    test('in pages and indexes, or cut short, is refused in plain words', () {
      final path = at('event.meow');
      fixture(path: path).dispose();
      final whole = File(path).readAsBytesSync();
      final pages = whole.length ~/ 4096;
      var refusals = 0;
      for (var page = 0; page < pages; page++) {
        for (final at in [0, 2048]) {
          final bytes = List.of(whole);
          bytes.fillRange(page * 4096 + at, page * 4096 + at + 512, 0);
          File(path).writeAsBytesSync(bytes);
          try {
            // Unused space may be zeroed without harm.
            final event = opened(path);
            expect(event.players, hasLength(8));
            expect(event.name, 'Saturday Quads');
          } on TournamentException catch (error) {
            refusals++;
            expect(plainMessage(error), isNot(contains('statement')));
            expect(plainMessage(error), contains('backup copy'));
          }
        }
      }
      expect(refusals, greaterThan(pages ~/ 2));
      for (final length in [4096, whole.length ~/ 2, whole.length - 4096]) {
        File(path).writeAsBytesSync(whole.sublist(0, length));
        expect(refused(path).message, contains('backup copy'));
      }
      expect(directory.listSync().map((file) => p.basename(file.path)), [
        'event.meow',
      ], reason: 'a refused event leaves nothing beside it');
    });

    test('in its newest history point opens, and says so', () {
      final path = at('event.meow');
      fixture(path: path).dispose();
      sqlite3.open(path)
        ..execute(
          "UPDATE node SET state=x'00' WHERE id=(SELECT MAX(id) FROM node)",
        )
        ..close();
      final c = TournamentController(SqliteEventRepository(path));
      addTearDown(c.dispose);
      expect(c.event!.players, hasLength(8));
      expect(c.openNotice, contains('history'));
      c.dismissOpenNotice();
      expect(c.openNotice, isNull);
    });

    test('is not suspected when release 1.5 dropped what 1.6.0 added', () {
      final path = at('event.meow');
      final c = fixture(path: path);
      c.change('Play-up rule', c.event!.copy(playUpLimit: 200));
      c.dispose();
      // 1.5.1 opened it and only noted a backup folder.
      sqlite3.open(path)
        ..execute(r"UPDATE event SET data=json_remove(data,'$.playUpLimit')")
        ..execute('PRAGMA user_version = 3')
        ..close();
      expect(opened(path).players, hasLength(8));
    });
  });

  test('a read-only file is called read-only, not a missing drive', () {
    if (Platform.isWindows) return;
    final path = at('event.meow');
    fixture(path: path).dispose();
    Process.runSync('chmod', ['444', path]);
    addTearDown(() => Process.runSync('chmod', ['644', path]));
    try {
      File(path).openSync(mode: FileMode.append).closeSync();
      markTestSkipped('File permissions are not enforced here.');
      return;
    } on FileSystemException {
      // As wanted.
    }
    expect(
      () => SqliteEventRepository(path),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('read-only'),
        ),
      ),
    );
  });

  group('a file written over in place while open', () {
    /// Puts [bytes] into the file at [path] as `cp` does: same file, new
    /// content.
    void writeOver(String path, List<int> bytes) {
      final shell = File(at('incoming'))..writeAsBytesSync(bytes);
      final result = Process.runSync('cp', [shell.path, path]);
      expect(result.exitCode, 0);
    }

    test('is noticed before saving, and the work is kept beside it', () {
      if (Platform.isWindows) return;
      final path = at('event.meow');
      final c = fixture(path: path);
      final older = File(path).readAsBytesSync();
      for (var i = 0; i < 4; i++) {
        c.change('Rename $i', c.event!.copy(name: 'Name $i'));
      }
      final last = c.event!;
      writeOver(path, older);
      expect(
        () => c.change('Rename', c.event!.copy(name: 'Mixed in')),
        throwsA(isA<EventFileOverwritten>()),
      );
      expect(c.fileProblem, EventFileProblem.overwritten);
      expect(c.event!.name, 'Name 3');
      expect(() => c.undo(), throwsA(isA<EventFileOverwritten>()));
      expect(
        () => c.repository.writePreference('draft', 'x'),
        throwsA(isA<EventFileOverwritten>()),
      );
      final kept = c.repository.keptCopy!;
      expect(c.fileWarning, contains(kept));
      c.dispose();
      // What the other program wrote is as it wrote it.
      expect(File(path).readAsBytesSync(), older);
      expect(opened(kept).encode(), last.encode());
      final again = TournamentController(SqliteEventRepository(kept));
      addTearDown(again.dispose);
      again.undo();
      expect(again.event!.name, 'Name 2');
    });

    test('is noticed when nothing is saved after it, and on closing', () {
      if (Platform.isWindows) return;
      for (final close in [false, true]) {
        final path = at('event-$close.meow');
        final c = fixture(path: path);
        final older = File(path).readAsBytesSync();
        c.change('Rename', c.event!.copy(name: 'Last'));
        writeOver(path, older);
        if (close) {
          c.dispose();
        } else {
          c.checkFile();
          expect(c.fileProblem, EventFileProblem.overwritten);
          addTearDown(c.dispose);
        }
        expect(opened(c.repository.keptCopy!).name, 'Last');
      }
    });

    test('is only concluded from content that could be read', () {
      if (Platform.isWindows) return;
      final path = at('event.meow');
      final repository = SqliteEventRepository(path);
      final c = TournamentController(repository)..create('Saturday Quads');
      addTearDown(c.dispose);
      final older = File(at('older'));
      expect(Process.runSync('cp', [path, older.path]).exitCode, 0);
      // Touched while its drive stumbles: nothing is known, so work goes on.
      File(path).setLastModifiedSync(DateTime(2020));
      repository.debugFailToRead = true;
      c.checkFile();
      expect(c.fileProblem, isNull);
      c.change('Rename', c.event!.copy(name: 'Later'));
      expect(c.event!.name, 'Later');
      repository.debugFailToRead = false;
      c.change('Rename', c.event!.copy(name: 'Later still'));
      expect(c.fileProblem, isNull);
      // Written over while it cannot be read: noticed at the next look.
      repository.debugFailToRead = true;
      expect(Process.runSync('cp', [older.path, path]).exitCode, 0);
      c.checkFile();
      expect(c.fileProblem, isNull);
      repository.debugFailToRead = false;
      c.checkFile();
      expect(c.fileProblem, EventFileProblem.overwritten);
      expect(opened(repository.keptCopy!).name, 'Later still');
    });

    test('is still noticed when a save came before it could be read', () {
      if (Platform.isWindows) return;
      final path = at('event.meow');
      final repository = SqliteEventRepository(path);
      final c = TournamentController(repository)..create('Saturday Quads');
      addTearDown(c.dispose);
      final older = at('older');
      expect(Process.runSync('cp', [path, older]).exitCode, 0);
      for (var i = 0; i < 30; i++) {
        c.change('Rename', c.event!.copy(name: 'Name $i'));
      }
      repository.debugFailToRead = true;
      expect(Process.runSync('cp', [older, path]).exitCode, 0);
      c.change('Rename', c.event!.copy(name: 'Last'));
      repository.debugFailToRead = false;
      c.checkFile();
      expect(c.fileProblem, EventFileProblem.overwritten);
      expect(opened(repository.keptCopy!).name, 'Last');
    });

    test('that was only touched, or got the same bytes, saves on', () {
      if (Platform.isWindows) return;
      final path = at('event.meow');
      final c = fixture(path: path);
      File(path).setLastModifiedSync(DateTime(2020));
      c.checkFile();
      expect(c.fileProblem, isNull);
      // Read by another process: reading it here would let go of its lock.
      final same = at('same');
      expect(Process.runSync('cp', [path, same]).exitCode, 0);
      expect(Process.runSync('cp', [same, path]).exitCode, 0);
      c.change('Rename', c.event!.copy(name: 'Later'));
      expect(c.fileProblem, isNull);
      // Still this event's alone: looking did not let go of it.
      final other = Process.runSync('python3', [
        '-c',
        'import sqlite3,sys\n'
            'c=sqlite3.connect(sys.argv[1],timeout=0)\n'
            'c.execute("begin exclusive")',
        path,
      ]);
      if (other.exitCode != 127) {
        expect(other.stderr, contains('locked'));
      }
      c.dispose();
      expect(opened(path).name, 'Later');
    });
  });

  group('saves left in a recovery file by a crash', () {
    /// An event killed between its last save and the moment that save
    /// reaches the .meow: both files as they lay, under [name].
    ({String path, Event last}) crashed(
      TournamentController c,
      String path,
      String name,
    ) {
      SqliteEventRepository.debugLeaveInRecoveryFile = true;
      c.change('Rename', c.event!.copy(name: 'Saved just before'));
      final copy = at(name);
      File(path).copySync(copy);
      File('$path-wal').copySync('$copy-wal');
      SqliteEventRepository.debugLeaveInRecoveryFile = false;
      expect(File('$copy-wal').lengthSync(), greaterThan(0));
      return (path: copy, last: c.event!);
    }

    test('are put into the event they belong to', () {
      final path = at('event.meow');
      final c = fixture(path: path);
      addTearDown(c.dispose);
      final crash = crashed(c, path, 'crashed.meow');
      expect(opened(crash.path).encode(), crash.last.encode());
      expect(
        directory.listSync().where((f) => f.path.contains('aside')),
        isEmpty,
      );
    });

    test('are set aside when an older copy has taken its place', () {
      final path = at('event.meow');
      final c = fixture(path: path);
      addTearDown(c.dispose);
      final backup = at('backup.meow');
      c.repository.backup(backup);
      final plain = File(path).copySync(at('plain.meow')).path;
      final before = c.event!;
      for (var i = 0; i < 3; i++) {
        c.change(
          'Rename $i',
          c.event!.copy(name: 'Name $i', notes: 'n' * 9000),
        );
      }
      crashed(c, path, 'crashed.meow');
      final wal = File(at('crashed.meow-wal')).readAsBytesSync();
      for (final (i, older) in [backup, plain].indexed) {
        final restored = File(older).copySync(at('restored-$i.meow')).path;
        File('$restored-wal').writeAsBytesSync(wal);
        final again = TournamentController(SqliteEventRepository(restored));
        expect(again.event!.encode(), before.encode());
        expect(again.openNotice, contains('different copy'));
        again.change('Rename', again.event!.copy(name: 'Goes on'));
        again.dispose();
        expect(opened(restored).name, 'Goes on');
        // Kept, in case it was wanted after all.
        final aside = directory.listSync().whereType<File>().singleWhere(
          (f) => f.path.startsWith('$restored-wal-set-aside'),
        );
        expect(aside.readAsBytesSync(), wal);
      }
    });
  });

  group('a copy', () {
    test('is compared with the event, not taken on trust', () {
      if (Platform.isWindows) return;
      final path = at('event.meow');
      final c = fixture(path: path);
      addTearDown(c.dispose);
      // Enough that the players' rows are no longer held in memory, and
      // nothing that reads them back.
      SqliteEventRepository.debugVerifyWrites = false;
      addTearDown(() => SqliteEventRepository.debugVerifyWrites = true);
      final random = Random(7);
      for (var i = 0; i < 6; i++) {
        c.change(
          'Notes $i',
          c.event!.copy(
            notes: String.fromCharCodes([
              for (var n = 0; n < 700000; n++) 33 + random.nextInt(90),
            ]),
          ),
        );
      }
      c.change('Rename', c.event!.copy(name: 'Last saved', notes: ''));
      final last = c.event!;
      // The disk changes one letter by itself, which SQLite cannot notice:
      // even the file's time stays as it was.
      Process.runSync('touch', ['-r', path, at('time')]);
      final bytes = File(path).readAsBytesSync();
      final name = latin1.encode('Player 03');
      var changed = 0;
      for (var i = 0; i + name.length < bytes.length; i++) {
        var same = true;
        for (var n = 0; same && n < name.length; n++) {
          same = bytes[i + n] == name[n];
        }
        if (same) {
          bytes[i + name.length - 1]++;
          changed++;
        }
      }
      expect(changed, greaterThan(0));
      final file = File(path).openSync(mode: FileMode.writeOnlyAppend);
      addTearDown(file.closeSync);
      file
        ..setPositionSync(0)
        ..writeFromSync(bytes);
      Process.runSync('touch', ['-r', at('time'), path]);
      final copy = at('copy.meow');
      expect(c.repository.backup(copy), contains('not its earlier history'));
      expect(opened(copy).encode(), last.encode());
    });

    test('of a sound event says nothing is missing', () {
      final path = at('event.meow');
      final c = fixture(path: path);
      addTearDown(c.dispose);
      expect(c.repository.backup(at('copy.meow')), isNull);
    });

    test('to a folder that takes no files is refused in plain words', () {
      if (Platform.isWindows) return;
      final c = fixture(path: at('event.meow'));
      addTearDown(c.dispose);
      final folder = Directory(at('locked'))..createSync();
      Process.runSync('chmod', ['555', folder.path]);
      addTearDown(() => Process.runSync('chmod', ['755', folder.path]));
      try {
        File(p.join(folder.path, 'probe')).createSync();
        markTestSkipped('File permissions are not enforced here.');
        return;
      } on FileSystemException {
        // As wanted.
      }
      expect(
        () => c.repository.backup(p.join(folder.path, 'copy.meow')),
        throwsA(
          isA<TournamentException>().having(
            (e) => e.message,
            'message',
            allOf(contains(folder.path), isNot(contains('statement'))),
          ),
        ),
      );
    });
  });

  test('every save waits for the disk', () {
    final repository = SqliteEventRepository(at('event.meow'));
    addTearDown(repository.close);
    expect(repository.debugPragma('synchronous'), 2);
    expect(repository.debugPragma('journal_mode'), 'wal');
  });

  test('a drive pulled out from under a save is said to have gone', () {
    if (!Platform.isLinux) return;
    final path = at('event.meow');
    final c = fixture(path: path);
    addTearDown(c.dispose);
    // Put something that cannot be written behind the handles SQLite holds.
    final dup2 = DynamicLibrary.process()
        .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
          'dup2',
        );
    final open = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Int32),
          int Function(Pointer<Utf8>, int)
        >('open');
    final dead = using(
      (arena) => open('/dev/null'.toNativeUtf8(allocator: arena), 0),
    );
    var pulled = 0;
    for (final link in Directory(
      '/proc/self/fd',
    ).listSync(followLinks: false)) {
      final fd = int.tryParse(p.basename(link.path));
      if (fd == null || link is! Link) continue;
      String target;
      try {
        target = link.targetSync();
      } on FileSystemException {
        continue;
      }
      if (target == path || target == '$path-wal') {
        dup2(dead, fd);
        pulled++;
      }
    }
    expect(pulled, greaterThan(0));
    expect(
      () => c.change('Rename', c.event!.copy(name: 'Lost?')),
      throwsA(isA<EventFileUnreachable>()),
    );
    expect(c.fileProblem, EventFileProblem.unreachable);
    expect(c.event!.name, 'Saturday Quads');
  });
}
