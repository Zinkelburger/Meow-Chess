import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:meow_chess/application/event_repository.dart';
import 'package:meow_chess/application/tournament_controller.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import '../support.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('meow-storage-'));
  tearDown(() => directory.deleteSync(recursive: true));
  test(
    'reopen and SQLite backup preserve exactly their committed revision',
    () async {
      final source = p.join(directory.path, 'event.meow'),
          copy = p.join(directory.path, 'backup.meow');
      final c = fixture(path: source);
      c.post(await c.propose());
      final game = c.event!.games.first.id;
      c.recordResult(game, Outcome.whiteWin);
      final expected = c.event!.encode();
      c.repository.backup(copy);
      c.recordResult(game, Outcome.draw);
      c.dispose();
      final backup = SqliteEventRepository(copy);
      expect(backup.load()!.encode(), expected);
      backup.close();
      final reopened = SqliteEventRepository(source);
      expect(reopened.load()!.games.first.outcome, Outcome.draw);
      reopened.close();
    },
  );
  test(
    'stale write and invalid mutation leave state and history untouched',
    () {
      final c = fixture(path: p.join(directory.path, 'event.meow'));
      addTearDown(c.dispose);
      final before = c.event!, count = c.repository.history().length;
      expect(
        () => c.repository.commit(
          before.copy(name: 'Wrong'),
          expectedRevision: 0,
          action: 'Stale',
        ),
        throwsA(isA<TournamentException>()),
      );
      expect(
        () => c.repository.commit(
          before.copy(players: [...before.players, before.players.first]),
          expectedRevision: before.revision,
          action: 'Invalid',
        ),
        throwsA(isA<TournamentException>()),
      );
      expect(c.repository.load()!.encode(), before.encode());
      expect(c.repository.history().length, count);
    },
  );
  test('second connection cannot acquire ownership of an open event', () {
    final path = p.join(directory.path, 'event.meow');
    final c = fixture(path: path);
    addTearDown(c.dispose);
    expect(
      () => SqliteEventRepository(path),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('open in another window'),
        ),
      ),
    );
    // The refused opener must not disturb the owner.
    c.savePlayer(c.event!.players.first.copy(notes: 'Still writable'));
    expect(c.repository.load()!.players.first.notes, 'Still writable');
  });
  test('failed backup preserves local results and exposes failure', () {
    final c = fixture(path: p.join(directory.path, 'event.meow'));
    addTearDown(c.dispose);
    final notDirectory = File(p.join(directory.path, 'ordinary-file'))
      ..writeAsStringSync('keep');
    c.change('Backup config', c.event!.copy(backupFolder: notDirectory.path));
    c.secondaryBackup();
    expect(c.backupWarning, contains('the event file itself is saved'));
    expect(notDirectory.readAsStringSync(), 'keep');
    expect(c.repository.load()!.players.length, 8);
  });
  test(
    'opening an unrelated SQLite file refuses without changing its schema or bytes',
    () {
      final path = p.join(directory.path, 'unrelated.meow');
      final db = sqlite3.open(path);
      db.execute('CREATE TABLE unrelated (value TEXT)');
      db.execute("INSERT INTO unrelated VALUES('preserve me')");
      db.close();
      final original = File(path).readAsBytesSync();
      expect(
        () => SqliteEventRepository(path),
        throwsA(isA<TournamentException>()),
      );
      expect(File(path).readAsBytesSync(), original);
      final check = sqlite3.open(path);
      expect(
        check
            .select("SELECT name FROM sqlite_master WHERE type='table'")
            .map((r) => r['name']),
        ['unrelated'],
      );
      check.close();
    },
  );
  test('future schema is refused without rewriting it', () {
    final path = p.join(directory.path, 'future.meow');
    final db = sqlite3.open(path);
    db.execute('PRAGMA user_version=999');
    db.close();
    expect(
      () => SqliteEventRepository(path),
      throwsA(isA<TournamentException>()),
    );
    final check = sqlite3.open(path);
    expect(check.select('PRAGMA user_version').first.values.first, 999);
    check.close();
  });
  for (final version in [0, 1, 2]) {
    test('an unrelated event table at version $version is not migrated', () {
      final path = p.join(directory.path, 'unrelated-event.meow');
      final db = sqlite3.open(path);
      db.execute('CREATE TABLE event (title TEXT)');
      db.execute("INSERT INTO event VALUES('preserve me')");
      db.execute('PRAGMA user_version=$version');
      db.close();
      final original = File(path).readAsBytesSync();
      expect(
        () => SqliteEventRepository(path),
        throwsA(isA<TournamentException>()),
      );
      expect(File(path).readAsBytesSync(), original);
      final check = sqlite3.open(path);
      try {
        expect(
          check.select('PRAGMA user_version').single.values.single,
          version,
        );
        expect(
          check.select('PRAGMA journal_mode').single.values.single,
          'delete',
        );
        expect(
          check
              .select("SELECT name FROM sqlite_master WHERE type='table'")
              .map((row) => row['name']),
          ['event'],
        );
      } finally {
        check.close();
      }
    });
  }
  for (final damage in ['missing table', 'invalid JSON', 'invalid event']) {
    test('opening a database with $damage leaves bytes and schema intact', () {
      final path = p.join(directory.path, 'damaged-event.meow');
      fixture(path: path).dispose();
      final inject = sqlite3.open(path);
      inject.execute('PRAGMA journal_mode = DELETE');
      switch (damage) {
        case 'missing table':
          inject.execute('DROP TABLE preference');
        case 'invalid JSON':
          inject.execute("UPDATE event SET data='{'");
        case 'invalid event':
          inject.execute(r"UPDATE event SET data=json_set(data, '$.name', '')");
      }
      final schema = inject
          .select('SELECT sql FROM sqlite_master ORDER BY name')
          .map((row) => row['sql'])
          .toList();
      inject.close();
      final original = File(path).readAsBytesSync();
      expect(
        () => SqliteEventRepository(path),
        throwsA(isA<TournamentException>()),
      );
      expect(File(path).readAsBytesSync(), original);
      final check = sqlite3.open(path);
      try {
        expect(
          check.select('PRAGMA user_version').single.values.single,
          SqliteEventRepository.schemaVersion,
        );
        expect(
          check.select('PRAGMA journal_mode').single.values.single,
          'delete',
        );
        expect(
          check
              .select('SELECT sql FROM sqlite_master ORDER BY name')
              .map((row) => row['sql']),
          schema,
        );
      } finally {
        check.close();
      }
    });
  }
  test('a reopened event keeps its WAL index in memory, not in -shm', () {
    // Reading the version before choosing exclusive locking once mapped a
    // shared-memory -shm file for every reopened event, which network
    // drives do not support reliably.
    final path = p.join(directory.path, 'reopened.meow');
    fixture(path: path).dispose();
    final reopened = SqliteEventRepository(path);
    addTearDown(reopened.close);
    reopened.writePreference('checked', 'yes');
    expect(reopened.crashProtected, isTrue);
    expect(File('$path-wal').existsSync(), isTrue, reason: 'still WAL');
    expect(File('$path-shm').existsSync(), isFalse);
    expect(
      () => SqliteEventRepository(path),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('open in another window'),
        ),
      ),
    );
  });
  test('preferences and interrupted drafts survive reopening', () {
    final path = p.join(directory.path, 'draft.meow');
    final c = fixture(path: path);
    c.repository.writePreference('player-draft-new', '{"name":"Half typed"}');
    c.dispose();
    final reopened = SqliteEventRepository(path);
    expect(reopened.readPreference('player-draft-new'), contains('Half typed'));
    reopened.close();
  });
  test(
    'mid-transaction SQL failure rolls back every affected table and audit row',
    () async {
      final path = p.join(directory.path, 'fault.meow');
      final c = fixture(path: path);
      c.post(await c.propose());
      final before = c.event!;
      c.dispose();
      final inject = sqlite3.open(path);
      // A result is saved by updating its game's row; a whole-event rewrite
      // inserts it.
      for (final write in ['INSERT', 'UPDATE']) {
        inject.execute(
          "CREATE TRIGGER fail_$write BEFORE $write ON game WHEN json_extract(NEW.data, '\$.outcome') = 'whiteWin' BEGIN SELECT RAISE(ABORT, 'injected write failure'); END",
        );
      }
      inject.close();
      final repository = SqliteEventRepository(path);
      try {
        final first = before.sections.first;
        final round = first.rounds.first;
        final after = before.copy(
          sections: [
            first.copy(
              rounds: [
                round.copy(
                  games: [
                    round.games.first.copy(outcome: Outcome.whiteWin),
                    ...round.games.skip(1),
                  ],
                ),
              ],
            ),
            ...before.sections.skip(1),
          ],
        );
        expect(
          () => repository.commit(
            after,
            expectedRevision: before.revision,
            action: 'Fault',
          ),
          throwsA(isA<SqliteException>()),
        );
        expect(repository.load()!.encode(), before.encode());
        expect(
          repository.history().any((row) => row['action'] == 'Fault'),
          false,
        );
      } finally {
        repository.close();
      }
    },
  );
  test('undo cannot erase the fact that a round has started', () async {
    final c = fixture();
    addTearDown(c.dispose);
    c.post(await c.propose());
    c.startRound(c.event!.sections.first.id);
    final started = c.event!.encode(), audit = c.repository.history().length;
    // Refused unless the TD confirms removing the start; see history_test.
    expect(c.undo, throwsA(isA<TournamentException>()));
    expect(c.event!.encode(), started);
    expect(c.repository.load()!.encode(), started);
    expect(c.repository.history().length, audit);
  });

  test(
    'a transaction SQLite already rolled back reports its own cause',
    () async {
      final path = p.join(directory.path, 'auto-rollback.meow');
      final c = fixture(path: path);
      c.post(await c.propose());
      final before = c.event!;
      c.dispose();
      final inject = sqlite3.open(path);
      // RAISE(ROLLBACK) ends the transaction inside SQLite, as a full disk can.
      for (final write in ['INSERT', 'UPDATE']) {
        inject.execute(
          "CREATE TRIGGER lose_$write BEFORE $write ON game WHEN json_extract(NEW.data, '\$.outcome') = 'draw' BEGIN SELECT RAISE(ROLLBACK, 'injected rollback'); END",
        );
      }
      inject.close();
      final reopened = TournamentController(SqliteEventRepository(path));
      addTearDown(reopened.dispose);
      expect(
        () => reopened.recordResult(before.games.first.id, Outcome.draw),
        throwsA(
          isA<SqliteException>().having(
            (e) => e.message,
            'message',
            contains('injected rollback'),
          ),
        ),
      );
      expect(reopened.repository.load()!.encode(), before.encode());
      // The connection is still usable after the failed command.
      reopened.recordResult(before.games.first.id, Outcome.whiteWin);
      expect(reopened.event!.revision, before.revision + 1);
    },
  );
  test('backups publish complete files only and never overwrite', () {
    final c = fixture(path: p.join(directory.path, 'event.meow'));
    addTearDown(c.dispose);
    final target = p.join(directory.path, 'copies', 'nested', 'copy.meow');
    c.repository.backup(target);
    final bytes = File(target).readAsBytesSync();
    expect(
      () => c.repository.backup(target),
      throwsA(isA<TournamentException>()),
    );
    expect(File(target).readAsBytesSync(), bytes);
    final leftovers = Directory(
      p.dirname(target),
    ).listSync().map((f) => p.basename(f.path));
    expect(leftovers, ['copy.meow']);
    final copy = SqliteEventRepository(target);
    addTearDown(copy.close);
    expect(copy.load()!.encode(), c.event!.encode());
  });
  test(
    'confirmed save replaces a closed event with the complete new event',
    () {
      final target = p.join(directory.path, 'existing.meow');
      final old = fixture(path: target);
      final oldId = old.event!.id;
      old.dispose();
      final fresh = TournamentController(SqliteEventRepository(':memory:'));
      addTearDown(fresh.dispose);
      fresh.create('Replacement tournament');
      fresh.repository.backup(target, replaceExisting: true);
      final reopened = SqliteEventRepository(target);
      addTearDown(reopened.close);
      expect(reopened.load()!.encode(), fresh.event!.encode());
      expect(reopened.load()!.id, isNot(oldId));
      expect(reopened.history(), hasLength(1));
      expect(
        directory.listSync().where((f) => f.path.endsWith('.partial')),
        isEmpty,
      );
    },
  );

  test('confirmed save can replace a non-database file', () {
    final target = p.join(directory.path, 'existing.meow');
    File(target).writeAsStringSync('old contents');
    final c = fixture();
    addTearDown(c.dispose);
    c.repository.backup(target, replaceExisting: true);
    final reopened = SqliteEventRepository(target);
    addTearDown(reopened.close);
    expect(reopened.load()!.encode(), c.event!.encode());
  });

  test(
    'replacement recovers harmless journals left by read-only inspection',
    () {
      final target = p.join(directory.path, 'inspected.meow');
      final previous = fixture(path: target);
      previous.dispose();
      final inspection = sqlite3.open(target, mode: OpenMode.readOnly);
      inspection.select('SELECT * FROM event');
      inspection.close();
      expect(File('$target-wal').existsSync(), true);
      final fresh = fixture();
      addTearDown(fresh.dispose);
      fresh.repository.backup(target, replaceExisting: true);
      final reopened = SqliteEventRepository(target);
      addTearDown(reopened.close);
      expect(reopened.load()!.encode(), fresh.event!.encode());
    },
  );

  test(
    'active ownership protects database and journal aliases until close',
    () {
      final path = p.join(directory.path, 'owned.data');
      final c = fixture(path: path);
      expect(SqliteEventRepository.ownsPath(path), true);
      for (final suffix in ['-wal', '-shm', '-journal']) {
        expect(SqliteEventRepository.ownsPath('$path$suffix'), true);
      }
      if (!Platform.isWindows) {
        final alias = p.join(directory.path, 'alias.csv');
        Link(alias).createSync(path);
        expect(SqliteEventRepository.ownsPath(alias), true);
      }
      c.dispose();
      expect(SqliteEventRepository.ownsPath(path), false);
    },
  );

  test('failed initial load releases exclusive ownership', () {
    final path = p.join(directory.path, 'invalid-event.meow');
    fixture(path: path).dispose();
    final inject = sqlite3.open(path);
    inject.execute("UPDATE event SET data='{'");
    inject.close();
    expect(
      () => TournamentController(SqliteEventRepository(path)),
      throwsA(isA<EventFileDamaged>()),
    );
    final reader = sqlite3.open(path);
    try {
      expect(reader.select('SELECT data FROM event').single['data'], '{');
    } finally {
      reader.close();
    }
  });

  for (final transaction in ['BEGIN', 'BEGIN IMMEDIATE']) {
    test('replacement preserves a DELETE-mode $transaction transaction', () {
      final target = p.join(directory.path, 'delete-open.meow');
      final original = fixture(path: target);
      final originalState = original.event!.encode();
      original.dispose();
      final reader = sqlite3.open(target);
      var readerClosed = false;
      addTearDown(() {
        if (!readerClosed) reader.close();
      });
      reader.execute('PRAGMA journal_mode = DELETE');
      reader.execute(transaction);
      final expected = reader.select('SELECT data FROM event').single['data'];
      expect(File('$target-wal').existsSync(), false);
      expect(File('$target-journal').existsSync(), false);
      final fresh = fixture();
      addTearDown(fresh.dispose);
      expect(
        () => fresh.repository.backup(target, replaceExisting: true),
        throwsA(isA<TournamentException>()),
      );
      expect(reader.select('SELECT data FROM event').single['data'], expected);
      reader.execute('ROLLBACK');
      reader.close();
      readerClosed = true;
      // The refusal must leave the original independently readable.
      final reopened = SqliteEventRepository(target);
      try {
        expect(reopened.load()!.encode(), originalState);
      } finally {
        reopened.close();
      }
    });
  }

  test('replacement refuses an active reader even when its WAL is empty', () {
    final target = p.join(directory.path, 'read-open.meow');
    final previous = fixture(path: target);
    previous.dispose();
    final reader = sqlite3.open(target, mode: OpenMode.readOnly);
    addTearDown(reader.close);
    reader.execute('BEGIN');
    final expected = reader.select('SELECT data FROM event').first['data'];
    expect(File('$target-wal').lengthSync(), 0);
    final fresh = fixture();
    addTearDown(fresh.dispose);
    expect(
      () => fresh.repository.backup(target, replaceExisting: true),
      throwsA(isA<TournamentException>()),
    );
    expect(reader.select('SELECT data FROM event').first['data'], expected);
  });

  test('replacement refuses the source and another live event', () {
    final source = p.join(directory.path, 'source.meow');
    final target = p.join(directory.path, 'open.meow');
    final c = fixture(path: source);
    final other = fixture(path: target);
    addTearDown(c.dispose);
    addTearDown(other.dispose);
    final before = other.event!.encode();
    for (final destination in [source, target]) {
      expect(
        () => c.repository.backup(destination, replaceExisting: true),
        throwsA(isA<TournamentException>()),
      );
    }
    expect(other.repository.load()!.encode(), before);
    other.change('Rename', other.event!.copy(name: 'Still writable'));
    expect(other.event!.name, 'Still writable');
  });

  test('replacement preserves unrecovered database journals', () {
    final target = p.join(directory.path, 'recovery.meow');
    final c = fixture();
    addTearDown(c.dispose);
    File(target).writeAsStringSync('original');
    final journal = File('$target-wal')..writeAsStringSync('recovery data');
    expect(
      () => c.repository.backup(target, replaceExisting: true),
      throwsA(isA<TournamentException>()),
    );
    expect(File(target).readAsStringSync(), 'original');
    expect(journal.readAsStringSync(), 'recovery data');
  });

  test('backup cannot replace live recovery files or their aliases', () {
    final path = p.join(directory.path, 'event.meow');
    final owner = fixture(path: path);
    final expected = owner.event!.encode();
    final copy = fixture();
    addTearDown(copy.dispose);
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final recovery = '$path$suffix';
      final before = FileSystemEntity.typeSync(recovery, followLinks: false);
      for (final writer in [owner, copy]) {
        expect(
          () => writer.repository.backup(recovery, replaceExisting: true),
          throwsA(isA<TournamentException>()),
        );
      }
      expect(FileSystemEntity.typeSync(recovery, followLinks: false), before);
    }
    if (!Platform.isWindows) {
      final alias = p.join(directory.path, 'wal-alias.meow');
      Link(alias).createSync('$path-wal');
      expect(
        () => copy.repository.backup(alias, replaceExisting: true),
        throwsA(isA<TournamentException>()),
      );
      expect(Link(alias).targetSync(), '$path-wal');
    }
    // Do not read recovery files through raw handles while SQLite owns them:
    // closing such a handle can release the process's POSIX database locks.
    owner.dispose();
    final reopened = SqliteEventRepository(path);
    try {
      expect(reopened.load()!.encode(), expected);
    } finally {
      reopened.close();
    }
  });

  test('backup refuses recovery filenames even without an open owner', () {
    final c = fixture();
    addTearDown(c.dispose);
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final recovery = File(p.join(directory.path, 'closed.meow$suffix'))
        ..writeAsStringSync('Recovery data');
      expect(
        () => c.repository.backup(recovery.path, replaceExisting: true),
        throwsA(isA<TournamentException>()),
      );
      expect(recovery.readAsStringSync(), 'Recovery data');
    }
  });

  test('a non-database file is refused and left byte-for-byte intact', () {
    final path = p.join(directory.path, 'notes.meow');
    File(path).writeAsStringSync('Round 1 pairings, not a database\n' * 200);
    final original = File(path).readAsBytesSync();
    expect(
      () => SqliteEventRepository(path),
      throwsA(
        isA<TournamentException>().having(
          (e) => e.message,
          'message',
          contains('not a Meow-Chess event'),
        ),
      ),
    );
    expect(File(path).readAsBytesSync(), original);
  });
  test(
    'what is on disk mid-session opens with every result and all history',
    () async {
      // Power goes out: no close. The event file and its WAL as they lie on
      // disk must be the whole event, and after a save the WAL is empty.
      final path = p.join(directory.path, 'live.meow');
      final c = fixture(path: path, format: Format.swiss);
      addTearDown(c.dispose);
      c.post(await c.propose());
      for (final g in c.event!.sections.first.rounds.single.games) {
        c.recordResult(g.id, Outcome.whiteWin);
      }
      final expected = c.event!.encode(), nodes = c.graph.nodes.length;
      expect(File('$path-wal').lengthSync(), 0);
      final copy = Directory(p.join(directory.path, 'copy'))..createSync();
      for (final suffix in ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        if (file.existsSync()) {
          file.copySync(p.join(copy.path, 'live.meow$suffix'));
        }
      }
      final reopened = SqliteEventRepository(p.join(copy.path, 'live.meow'));
      try {
        expect(reopened.load()!.encode(), expected);
        expect(reopened.historyGraph().nodes.length, nodes);
      } finally {
        reopened.close();
      }
    },
  );
  test('undo history is durable across closing and reopening', () {
    final path = p.join(directory.path, 'undo.meow');
    final c = fixture(path: path);
    c.savePlayer(c.event!.players.first.copy(notes: 'Arrives late'));
    final label = c.undoLabel;
    c.dispose();
    final reopened = TournamentController(SqliteEventRepository(path));
    addTearDown(reopened.dispose);
    expect(reopened.undoLabel, label);
    reopened.undo();
    expect(reopened.event!.players.first.notes, isEmpty);
  });
  test(
    'a mixed day survives closing and reopening after every command',
    () async {
      final path = p.join(directory.path, 'day.meow');
      var c = fixture(count: 22, path: path);
      var commands = c.repository.history().length;
      void reopen() {
        final expected = c.event!.encode();
        c.dispose();
        c = TournamentController(SqliteEventRepository(path));
        expect(c.event!.encode(), expected);
        expect(c.repository.history().length, ++commands);
      }

      for (var round = 0; round < 3; round++) {
        c.post(await c.propose());
        reopen();
        for (final (i, g)
            in c.event!.games
                .where((g) => !g.outcome.resolved)
                .toList()
                .indexed) {
          c.recordResult(g.id, Outcome.values[1 + i % 6]);
          reopen();
        }
      }
      addTearDown(() => c.dispose());
      expect(c.event!.sections.every((s) => s.finished), true);
      expect(c.event!.revision, commands);
    },
  );
  test('a practice copy cannot undo back into the original event', () async {
    final real = fixture(path: p.join(directory.path, 'real.meow'));
    real.change(
      'Backups',
      real.event!.copy(backupFolder: p.join(directory.path, 'backups')),
    );
    final copyPath = p.join(directory.path, 'copy.meow');
    real.repository.backup(copyPath);
    real.dispose();
    await markPracticeCopy(copyPath);
    final copy = TournamentController(SqliteEventRepository(copyPath));
    addTearDown(copy.dispose);
    final marked = copy.event!.encode();
    expect(copy.undo, throwsA(isA<TournamentException>()));
    expect(copy.event!.encode(), marked);
    expect(copy.event!.backupFolder, isEmpty);
    expect(copy.event!.practice, true);
  });
}
