import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/infrastructure/browser_files.dart';
import 'package:sqlite3/sqlite3.dart';

/// Stands in for IndexedDB: stores a whole transaction or refuses it.
class _Store implements BrowserFileStore {
  bool full = false;

  /// Held while set, as a slow browser holds a transaction.
  Completer<void>? slow;
  bool lost = false;
  int transactions = 0;
  final _files = <String, (int, Map<int, Uint8List>)>{};

  @override
  Future<void> write(List<StoredFileChange> changes) async {
    await slow?.future;
    // A turn of the event loop, as any answer from the browser takes.
    await Future<void>.delayed(Duration.zero);
    if (lost) {
      lost = false;
      _files.clear();
      throw const StoredFilesLost();
    }
    if (full && changes.any((c) => c.length != null)) {
      throw Exception('QuotaExceededError');
    }
    transactions++;
    for (final change in changes) {
      if (change.length == null) {
        _files.remove(change.path);
        continue;
      }
      final blocks = {...?_files[change.path]?.$2}
        ..removeWhere((offset, _) => offset >= change.keep);
      _files[change.path] = (change.length!, blocks..addAll(change.blocks));
    }
  }

  /// What a reload would find.
  Map<String, Uint8List> read() => {
    for (final MapEntry(key: path, value: (length, blocks)) in _files.entries)
      path: () {
        final whole = Uint8List(
          (length ~/ browserBlockSize + 1) * browserBlockSize,
        );
        for (final MapEntry(key: offset, value: block) in blocks.entries) {
          if (offset < length) whole.setAll(offset, block);
        }
        return Uint8List.sublistView(whole, 0, length);
      }(),
  };
}

void main() {
  var names = 0;

  /// The browser's file system over [store], as after loading the page.
  BrowserFileSystem load(_Store store, {void Function()? onChanged}) {
    final files = BrowserFileSystem(
      store,
      files: store.read(),
      retryEvery: const Duration(milliseconds: 20),
      onChanged: onChanged,
      name: 'browser-test-${names++}',
    );
    sqlite3.registerVirtualFileSystem(files);
    addTearDown(() => sqlite3.unregisterVirtualFileSystem(files));
    return files;
  }

  Database open(BrowserFileSystem files) {
    final db = sqlite3.open('/events/e.meow', vfs: files.name)
      ..execute('PRAGMA locking_mode = EXCLUSIVE')
      ..execute(
        'CREATE TABLE IF NOT EXISTS result (id INTEGER PRIMARY KEY, v TEXT)',
      );
    addTearDown(db.close);
    return db;
  }

  void enter(Database db, int from, int count) {
    for (var i = from; i < from + count; i++) {
      db
        ..execute('BEGIN IMMEDIATE')
        ..execute('INSERT INTO result VALUES(?,?)', [i, 'result $i ' * 200])
        ..execute('COMMIT');
    }
  }

  /// The results a reload would find; fails when the database is damaged.
  List<int> reloaded(_Store store) {
    final db = open(load(store));
    expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    return [
      for (final row in db.select('SELECT id FROM result ORDER BY id'))
        row['id'] as int,
    ];
  }

  test('a save counts as stored only once the browser says so', () async {
    final store = _Store();
    final files = load(store);
    final db = open(files);
    enter(db, 1, 2);
    expect(files.isStored('/events/e.meow'), isFalse);
    expect(await files.flush(), isTrue);
    expect(files.isStored('/events/e.meow'), isTrue);
    store.slow = Completer();
    enter(db, 3, 1);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(files.isStored('/events/e.meow'), isFalse);
    expect(files.refusal('/events/e.meow'), isNull);
    // One more while the first is on its way.
    enter(db, 4, 1);
    store.slow!.complete();
    store.slow = null;
    await files.flush();
    expect(files.isStored('/events/e.meow'), isTrue);
    expect(reloaded(store), [1, 2, 3, 4]);
  });

  test('results entered with storage full are kept, said, and stored once '
      'there is room', () async {
    final store = _Store();
    var told = 0;
    final files = load(store, onChanged: () => told++);
    final db = open(files);
    enter(db, 1, 3);
    await files.flush();
    store.full = true;
    enter(db, 4, 3);
    expect(await files.flush(), isFalse);
    expect(files.refusal('/events/e.meow'), isNotNull);
    expect(files.isStored('/events/e.meow'), isFalse);
    expect(files.anyRefused, isTrue);
    // What is stored is the last state stored in full, not a mixture.
    expect(reloaded(store), [1, 2, 3]);
    enter(db, 7, 2);
    await files.flush();
    expect(reloaded(store), [1, 2, 3]);
    // Room again: nothing has to be entered or pressed.
    store.full = false;
    told = 0;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(told, greaterThan(0));
    expect(files.allStored, isTrue);
    expect(files.refusal('/events/e.meow'), isNull);
    expect(reloaded(store), [1, 2, 3, 4, 5, 6, 7, 8]);
    enter(db, 9, 1);
    await files.flush();
    expect(reloaded(store), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
  });

  test('a database and its journal are stored together', () async {
    final store = _Store();
    final files = load(store);
    enter(open(files), 1, 5);
    await files.flush();
    final before = store.transactions;
    final scratch = sqlite3.open('/scratch/copy.meow', vfs: files.name)
      ..execute('CREATE TABLE t (v)');
    scratch.close();
    files.xDelete('/scratch/copy.meow', 0);
    if (files.xAccess('/scratch/copy.meow-journal', 0) != 0) {
      files.xDelete('/scratch/copy.meow-journal', 0);
    }
    await files.flush();
    expect(store.transactions, before, reason: 'a scratch copy is not stored');
    expect(store.read().keys.where((k) => k.startsWith('/scratch')), isEmpty);
  });

  test('deleting an event is stored even while the browser is full', () async {
    final store = _Store();
    final files = load(store);
    final db = open(files);
    enter(db, 1, 3);
    files
        .xOpen(Sqlite3Filename('/events/old.meow'), SqlFlag.SQLITE_OPEN_CREATE)
        .file
        .xWrite(Uint8List(9000), 0);
    await files.flush();
    store.full = true;
    enter(db, 4, 1);
    await files.flush();
    files.xDelete('/events/old.meow', 0);
    await files.flush();
    expect(store.read().keys, isNot(contains('/events/old.meow')));
    expect(reloaded(store), [1, 2, 3]);
    store.full = false;
    await files.flush();
    expect(reloaded(store), [1, 2, 3, 4]);
  });

  test('files the browser discarded are all stored again', () async {
    final store = _Store();
    final files = load(store);
    final db = open(files);
    enter(db, 1, 5);
    files
        .xOpen(Sqlite3Filename('/library.json'), SqlFlag.SQLITE_OPEN_CREATE)
        .file
        .xWrite(Uint8List.fromList([1, 2, 3]), 0);
    await files.flush();
    store.lost = true;
    enter(db, 6, 1);
    expect(await files.flush(), isTrue);
    expect(store.read()['/library.json'], [1, 2, 3]);
    expect(reloaded(store), [1, 2, 3, 4, 5, 6]);
  });

  test('whatever is written, cut, deleted and refused, the stored files are '
      'always an earlier state in full', () async {
    final random = Random(20261221);
    for (var round = 0; round < 30; round++) {
      final store = _Store();
      final files = load(store);
      final now = <String, List<int>>{};
      // Every state the group /a has been in between steps.
      final states = <String>{'null'};
      String state(List<int>? bytes) => '$bytes'.hashCode.toString();
      states.add(state(null));
      for (var step = 0; step < 60; step++) {
        store.full = random.nextInt(3) == 0;
        for (var n = random.nextInt(4); n >= 0; n--) {
          final path = '/f${random.nextInt(2)}';
          if (random.nextInt(8) == 0 && now.containsKey(path)) {
            files.xDelete(path, 0);
            now.remove(path);
            continue;
          }
          final file = files
              .xOpen(Sqlite3Filename(path), SqlFlag.SQLITE_OPEN_CREATE)
              .file;
          final bytes = now[path] ??= [];
          if (random.nextInt(3) == 0) {
            final size = random.nextInt(12000);
            file.xTruncate(size);
            while (bytes.length < size) {
              bytes.add(0);
            }
            bytes.length = size;
          } else {
            final at = random.nextInt(12000);
            final data = Uint8List.fromList([
              for (var i = random.nextInt(5000) + 1; i > 0; i--)
                random.nextInt(256),
            ]);
            file.xWrite(data, at);
            while (bytes.length < at + data.length) {
              bytes.add(0);
            }
            bytes.setAll(at, data);
          }
        }
        states.addAll([
          for (final p in const ['/f0', '/f1']) '$p${state(now[p])}',
        ]);
        if (random.nextBool()) await files.flush();
        final stored = store.read();
        for (final p in const ['/f0', '/f1']) {
          expect(
            stored[p] == null || states.contains('$p${state(stored[p])}'),
            isTrue,
            reason: 'round $round, step $step: $p is a mixture',
          );
        }
      }
      store.full = false;
      expect(await files.flush(), isTrue);
      expect(store.read(), now);
    }
  });
}
