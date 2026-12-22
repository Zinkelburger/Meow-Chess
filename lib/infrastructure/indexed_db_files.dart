import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'browser_files.dart';

/// The app's files in IndexedDB, in the layout package:sqlite3 gave them,
/// so events stored by earlier versions open here and the other way round:
///
/// * `files`: `{name, length}` under a number, the file's ID;
/// * `blocks`: 4096-byte buffers under `[file ID, offset]`.
class IndexedDbFiles implements BrowserFileStore {
  IndexedDbFiles._(this._name, this._database);

  static const _filesStore = 'files', _blocksStore = 'blocks';
  static final _stores = [_filesStore.toJS, _blocksStore.toJS].toJS;

  final String _name;
  web.IDBDatabase? _database;
  final _ids = <String, int>{};

  static Future<IndexedDbFiles> open(String name) async {
    final files = IndexedDbFiles._(name, null);
    await files._open();
    return files;
  }

  Future<void> _open() async {
    final request = web.window.indexedDB.open(_name, 1);
    request.onupgradeneeded = ((web.IDBVersionChangeEvent event) {
      if (event.oldVersion != 0) return;
      final database = request.result as web.IDBDatabase;
      database
          .createObjectStore(
            _filesStore,
            web.IDBObjectStoreParameters(autoIncrement: true),
          )
          .createIndex(
            'fileName',
            'name'.toJS,
            web.IDBIndexParameters(unique: true),
          );
      database.createObjectStore(_blocksStore);
    }).toJS;
    final database = (await _result(request)) as web.IDBDatabase;
    // The browser closes it when the site's data is cleared.
    database.onclose = ((web.Event _) => _database = null).toJS;
    _database = database;
    final store = database.transaction(_stores).objectStore(_filesStore);
    final (keys, entries) = await (
      _result(store.getAllKeys()),
      _result(store.getAll()),
    ).wait;
    _ids.clear();
    _lengths.clear();
    final ids = (keys as JSArray<JSNumber>).toDart;
    for (final (i, entry) in (entries as JSArray<_FileEntry>).toDart.indexed) {
      _ids[entry.name] = ids[i].toDartInt;
      _lengths[entry.name] = entry.length;
    }
  }

  final _lengths = <String, int>{};

  /// Every stored file whole, as at opening.
  Future<Map<String, Uint8List>> readAll() async {
    final out = <String, Uint8List>{};
    for (final MapEntry(key: name, value: id) in _ids.entries) {
      final bytes = Uint8List(_lengths[name]!);
      final store = _database!.transaction(_stores).objectStore(_blocksStore);
      final (keys, blocks) = await (
        _result(store.getAllKeys(_blocksOf(id))),
        _result(store.getAll(_blocksOf(id))),
      ).wait;
      final offsets = (keys as JSArray<JSArray<JSNumber>>).toDart;
      for (final (i, block)
          in (blocks as JSArray<JSArrayBuffer>).toDart.indexed) {
        final offset = offsets[i].toDart[1].toDartInt;
        if (offset >= bytes.length) continue;
        final left = bytes.length - offset;
        bytes.setAll(
          offset,
          block.toDart.asUint8List(
            0,
            left < browserBlockSize ? left : browserBlockSize,
          ),
        );
      }
      out[name] = bytes;
    }
    return out;
  }

  static web.IDBKeyRange _blocksOf(int id, [int from = 0]) =>
      web.IDBKeyRange.bound(
        [id.toJS, from.toJS].toJS,
        [id.toJS, 9007199254740992.toJS].toJS,
      );

  /// One transaction, so the browser stores all of it or nothing. It is
  /// stored when the transaction reports `complete`; an aborted one, which
  /// is how a full browser refuses, fails here.
  @override
  Future<void> write(List<StoredFileChange> changes) async {
    if (_database == null) {
      await _open();
      throw const StoredFilesLost();
    }
    final web.IDBTransaction transaction;
    try {
      transaction = _database!.transaction(
        _stores,
        'readwrite',
        // Report `complete` once it is on the disk, not only handed over.
        web.IDBTransactionOptions(durability: 'strict'),
      );
    } catch (_) {
      // The connection has gone without saying so.
      _database = null;
      rethrow;
    }
    final done = Completer<void>();
    void refuse(web.Event _) {
      if (done.isCompleted) return;
      final error = transaction.error;
      done.completeError(
        BrowserRefusedWrite(
          error == null
              ? 'the write was cancelled'
              : '${error.name}: ${error.message}',
        ),
      );
    }

    transaction
      ..oncomplete = ((web.Event _) {
        if (!done.isCompleted) done.complete();
      }).toJS
      ..onabort = refuse.toJS;
    final ids = Map.of(_ids);
    try {
      final files = transaction.objectStore(_filesStore);
      final blocks = transaction.objectStore(_blocksStore);
      for (final change in changes) {
        final stored = ids[change.path];
        if (change.length == null) {
          if (stored == null) continue;
          blocks.delete(_blocksOf(stored));
          files.delete(stored.toJS);
          ids.remove(change.path);
          continue;
        }
        final id =
            stored ??
            ids.values.fold(0, (high, id) => id > high ? id : high) + 1;
        ids[change.path] = id;
        if (stored != null) blocks.delete(_blocksOf(id, change.keep));
        for (final MapEntry(key: offset, value: block)
            in change.blocks.entries) {
          blocks.put(block.buffer.toJS, [id.toJS, offset.toJS].toJS);
        }
        files.put(
          _FileEntry(name: change.path, length: change.length!),
          id.toJS,
        );
      }
    } catch (_) {
      try {
        transaction.abort();
      } catch (_) {
        // Already over.
      }
      // Reported below only through this error.
      unawaited(done.future.catchError((Object _) {}));
      rethrow;
    }
    await done.future;
    _ids
      ..clear()
      ..addAll(ids);
  }

  static Future<JSAny?> _result(web.IDBRequest request) {
    final done = Completer<JSAny?>();
    request
      ..onsuccess = ((web.Event _) => done.complete(request.result)).toJS
      ..onerror = ((web.Event _) => done.completeError(
        BrowserRefusedWrite(
          '${request.error?.name}: ${request.error?.message}',
        ),
      )).toJS;
    return done.future;
  }
}

/// The browser would not read or store: usually `QuotaExceededError`, the
/// site being out of space.
class BrowserRefusedWrite implements Exception {
  const BrowserRefusedWrite(this.reason);
  final String reason;
  @override
  String toString() => 'The browser did not store the change ($reason).';
}

extension type _FileEntry._(JSObject _) implements JSObject {
  external factory _FileEntry({required String name, required int length});
  external String get name;
  external int get length;
}
