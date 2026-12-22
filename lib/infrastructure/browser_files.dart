import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sqlite3/common.dart';

import '../application/diagnostics.dart';

/// How a stored file is cut up: the block size of the IndexedDB layout
/// every browser version has used.
const browserBlockSize = 4096;

/// What has changed in one stored file, as it is now. It holds everything
/// needed to bring the stored file from its last stored state to this one.
class StoredFileChange {
  const StoredFileChange(
    this.path, {
    required this.length,
    required this.keep,
    required this.blocks,
  });
  final String path;

  /// The file's length now; null when it has been deleted.
  final int? length;

  /// Stored blocks from this offset on are dropped before [blocks] are put.
  final int keep;

  /// Whole blocks by their offset in the file, padded with zeros.
  final Map<int, Uint8List> blocks;
}

/// Where a browser keeps files: IndexedDB, or a stand-in for tests.
abstract interface class BrowserFileStore {
  /// Stores every one of [changes] or none of them. Completes only once the
  /// browser says they are stored, and fails when it refuses, for example
  /// because the site is out of space.
  Future<void> write(List<StoredFileChange> changes);
}

/// Everything stored was lost behind the app's back (site data cleared while
/// a tab was open), so each file has to be stored again whole.
class StoredFilesLost implements Exception {
  const StoredFilesLost();
  @override
  String toString() => 'The browser has discarded the stored files.';
}

/// SQLite's file system in the browser: files are held in memory, where
/// SQLite reads and writes them at once, and each change is then stored
/// through a [BrowserFileStore], which cannot answer at once.
///
/// It replaces the IndexedDB file system of package:sqlite3, which takes a
/// refused transaction for a finished one: the changes in it were dropped,
/// and later ones stored on top of what was missing. Here
///
/// * a file counts as stored ([isStored]) only after the browser has
///   confirmed the transaction holding its last change;
/// * a refused change stays pending and is tried again, together with
///   everything since, so what is stored is always an earlier state of the
///   file in full, never a mixture;
/// * a database and its rollback journal are stored in one transaction.
///
/// Changes are taken between the app's own steps, never during one: a save
/// runs from BEGIN to COMMIT without giving way, so no half-made save is
/// ever stored.
final class BrowserFileSystem extends BaseVirtualFileSystem {
  BrowserFileSystem(
    this._store, {
    Map<String, Uint8List> files = const {},
    this.retryEvery = const Duration(seconds: 10),
    this.onChanged,
    super.name = 'meow-browser',
  }) {
    for (final MapEntry(key: path, value: bytes) in files.entries) {
      final file = _memory
          .xOpen(Sqlite3Filename(path), SqlFlag.SQLITE_OPEN_CREATE)
          .file;
      if (bytes.isNotEmpty) file.xWrite(bytes, 0);
      _known.add(path);
    }
  }

  final BrowserFileStore _store;
  final _memory = InMemoryFileSystem(name: 'meow-browser-memory');

  /// How long to wait before trying a refused change again by itself.
  final Duration retryEvery;

  /// Called whenever [allStored] or [refusal] may have changed.
  void Function()? onChanged;

  /// Files that may exist in the store.
  final _known = <String>{};

  /// Changes not yet handed to the store.
  final _dirty = <String, _Dirty>{};

  /// Databases (with their journals) that have changes to store, in turn.
  final _queue = <String>{};
  String? _writing;
  final _refused = <String, Object>{};
  Timer? _retry;
  Completer<void>? _idle;

  /// Every file there is, stored or about to be.
  Iterable<String> get paths => _memory.fileData.keys;

  /// Whether every change to [path] is stored.
  bool isStored(String path) {
    final group = _group(path);
    return _writing != group && !_dirty.keys.any((p) => _group(p) == group);
  }

  bool get allStored => _writing == null && _dirty.isEmpty;

  /// Why the browser would not store the last changes to [path]; null once
  /// it has, or while it has not answered yet.
  Object? refusal(String path) => _refused[_group(path)];

  bool get anyRefused => _refused.isNotEmpty;

  /// Tries whatever is pending now, and waits until each of it has been
  /// stored or refused. True when everything is stored.
  Future<bool> flush() async {
    _queue.addAll(_dirty.keys.map(_group));
    unawaited(_pump());
    while (_writing != null || _queue.isNotEmpty) {
      await (_idle ??= Completer<void>()).future;
    }
    return allStored;
  }

  /// A database and the files SQLite keeps beside it are stored together.
  static String _group(String path) {
    for (final suffix in const ['-journal', '-wal', '-shm']) {
      if (path.endsWith(suffix)) {
        return path.substring(0, path.length - suffix.length);
      }
    }
    return path;
  }

  void _changed(String path, void Function(_Dirty dirty) mark) {
    mark(_dirty[path] ??= _Dirty(_known.contains(path) ? _noCut : 0));
    if (_queue.isEmpty && _writing == null) scheduleMicrotask(_pump);
    _queue.add(_group(path));
  }

  Future<void> _pump() async {
    if (_writing != null) return;
    while (_queue.isNotEmpty) {
      // Deletions first: they may make room for the rest.
      final group = _queue.firstWhere(
        (g) => !_memory.fileData.containsKey(g),
        orElse: () => _queue.first,
      );
      _queue.remove(group);
      final taken = <String, _Dirty>{
        for (final path in _dirty.keys.toList())
          if (_group(path) == group) path: _dirty.remove(path)!,
      };
      // Made and deleted since the last time, like a scratch copy.
      taken.removeWhere(
        (path, _) =>
            !_known.contains(path) && !_memory.fileData.containsKey(path),
      );
      if (taken.isEmpty) {
        if (_refused.remove(group) != null) onChanged?.call();
        continue;
      }
      final changes = [
        for (final MapEntry(key: path, value: dirty) in taken.entries)
          _change(path, dirty),
      ];
      _writing = group;
      onChanged?.call();
      Object? failure;
      try {
        await _store.write(changes);
      } catch (error) {
        failure = error;
      }
      _writing = null;
      if (failure == null) {
        _storingAgain = false;
        for (final change in changes) {
          change.length == null
              ? _known.remove(change.path)
              : _known.add(change.path);
        }
        if (_refused.remove(group) != null) {
          Diagnostics.record(
            'store in browser',
            'stored after being refused',
            context: {'path': group},
          );
        }
        // Whatever made room for this one may have made room for others.
        if (_refused.isNotEmpty &&
            changes.any((change) => change.length == null)) {
          _queue.addAll(_refused.keys);
        }
      } else {
        for (final MapEntry(key: path, value: dirty) in taken.entries) {
          (_dirty[path] ??= _Dirty(_noCut)).addAll(dirty);
        }
        if (failure is StoredFilesLost && !_storingAgain) {
          _storingAgain = true;
          _storeEverythingAgain();
          continue;
        }
        if (!_refused.containsKey(group)) {
          Diagnostics.record(
            'store in browser',
            'refused; kept in memory and tried again',
            error: failure,
            context: {'path': group},
          );
        }
        _refused[group] = failure;
        _retry ??= Timer(retryEvery, () {
          _retry = null;
          _queue.addAll(_refused.keys);
          unawaited(_pump());
        });
      }
      onChanged?.call();
    }
    _idle?.complete();
    _idle = null;
  }

  bool _storingAgain = false;

  void _storeEverythingAgain() {
    _known.clear();
    for (final MapEntry(key: path, value: data) in _memory.fileData.entries) {
      (_dirty[path] ??= _Dirty(0))
        ..cut(0)
        ..touch(0, data?.length ?? 0);
      _queue.add(_group(path));
    }
  }

  StoredFileChange _change(String path, _Dirty dirty) {
    final data = _memory.fileData[path];
    if (!_memory.fileData.containsKey(path)) {
      return StoredFileChange(path, length: null, keep: 0, blocks: const {});
    }
    final length = data?.length ?? 0;
    final bytes = data == null
        ? Uint8List(0)
        : data.buffer.asUint8List(data.offsetInBytes, length);
    return StoredFileChange(
      path,
      length: length,
      keep: dirty.keep,
      blocks: {
        for (final offset in dirty.blocks.toList()..sort())
          if (offset < length)
            offset: Uint8List(browserBlockSize)
              ..setAll(
                0,
                Uint8List.sublistView(
                  bytes,
                  offset,
                  math.min(length, offset + browserBlockSize),
                ),
              ),
      },
    );
  }

  @override
  int xAccess(String path, int flags) => _memory.xAccess(path, flags);

  @override
  void xDelete(String path, int syncDir) {
    _memory.xDelete(path, syncDir);
    _changed(path, (dirty) => dirty.cut(0));
  }

  @override
  String xFullPathName(String path) => _memory.xFullPathName(path);

  @override
  XOpenResult xOpen(Sqlite3Filename path, int flags) {
    final name = path.path ?? random.nextInt(0x7fffffff).toRadixString(16);
    final created = _memory.xAccess(name, 0) == 0;
    final opened = _memory.xOpen(Sqlite3Filename(name), flags);
    // SQLite's own temporary files are never stored.
    final temporary =
        path.path == null || flags & SqlFlag.SQLITE_OPEN_DELETEONCLOSE != 0;
    if (temporary) {
      return (outFlags: opened.outFlags, file: opened.file);
    }
    if (created) _changed(name, (dirty) => dirty.cut(0));
    return (
      outFlags: opened.outFlags,
      file: _BrowserFile(this, name, opened.file),
    );
  }

  @override
  void xSleep(Duration duration) {}
}

/// Larger than any file: nothing stored needs to be dropped.
const _noCut = 0x10000000000000;

/// Which parts of a file differ from the stored copy.
class _Dirty {
  _Dirty(this.keep);

  /// Stored bytes from here on are out of date.
  int keep;
  final blocks = <int>{};

  void touch(int start, int end) {
    for (
      var block = start ~/ browserBlockSize * browserBlockSize;
      block < end;
      block += browserBlockSize
    ) {
      blocks.add(block);
    }
  }

  void cut(int length) {
    if (length >= keep) return;
    keep = (length + browserBlockSize - 1) ~/ browserBlockSize;
    keep *= browserBlockSize;
    // The last block kept has lost its end.
    if (length % browserBlockSize != 0) touch(length, length + 1);
  }

  void addAll(_Dirty other) {
    keep = math.min(keep, other.keep);
    blocks.addAll(other.blocks);
  }
}

class _BrowserFile implements VirtualFileSystemFileV1 {
  _BrowserFile(this._files, this._path, this._file);
  final BrowserFileSystem _files;
  final String _path;
  final VirtualFileSystemFile _file;

  @override
  void xRead(Uint8List target, int fileOffset) =>
      _file.xRead(target, fileOffset);

  @override
  void xWrite(Uint8List buffer, int fileOffset) {
    final before = _file.xFileSize();
    _file.xWrite(buffer, fileOffset);
    _files._changed(
      _path,
      // A write past the end also defines the gap before it.
      (dirty) =>
          dirty.touch(math.min(before, fileOffset), fileOffset + buffer.length),
    );
  }

  @override
  void xTruncate(int size) {
    final before = _file.xFileSize();
    _file.xTruncate(size);
    _files._changed(
      _path,
      (dirty) => size < before ? dirty.cut(size) : dirty.touch(before, size),
    );
  }

  @override
  int xFileSize() => _file.xFileSize();
  @override
  void xClose() => _file.xClose();
  @override
  void xSync(int flags) {}
  @override
  void xLock(int mode) => _file.xLock(mode);
  @override
  void xUnlock(int mode) => _file.xUnlock(mode);
  @override
  int xCheckReservedLock() => _file.xCheckReservedLock();
  @override
  int xFileControl(int op, int ptr) => SqlError.SQLITE_NOTFOUND;
  @override
  int get xDeviceCharacteristics => 0;
  @override
  int get xSectorSize => browserBlockSize;
}
