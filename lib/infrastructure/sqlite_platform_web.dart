import 'dart:async';
import 'dart:js_interop';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/wasm.dart';
import 'package:web/web.dart' as web;

import '../application/diagnostics.dart';
import 'browser_files.dart';
import 'indexed_db_files.dart';

/// The browser's SQLite: sqlite3.wasm (served beside the app) over files
/// kept in IndexedDB, so events survive closing the tab. Loaded once by
/// [initializeWebStorage] before the app starts.
late final WasmSqlite3 _sqlite3;
late final BrowserFileSystem _files;

CommonSqlite3 get sqlite3 => _sqlite3;

/// Told whenever a change has been stored, or refused, and when the browser
/// answers whether it will keep the events ([webStorageKept]).
final webStorage = WebStorageChanges._();

class WebStorageChanges extends ChangeNotifier {
  WebStorageChanges._();
  void _changed() => notifyListeners();
}

/// Whether the browser has promised not to delete the events by itself when
/// it runs short of space. Null until it has answered.
bool? webStorageKept;

Future<void> initializeWebStorage() async {
  _sqlite3 = await WasmSqlite3.loadFromUrl(Uri.base.resolve('sqlite3.wasm'));
  final store = await IndexedDbFiles.open('meow-chess');
  _files = BrowserFileSystem(
    store,
    files: await store.readAll(),
    onChanged: webStorage._changed,
  );
  _sqlite3.registerVirtualFileSystem(_files, makeDefault: true);
  try {
    webStorageKept =
        (await web.window.navigator.storage.persisted().toDart).toDart;
  } catch (_) {
    // An old browser; asking below records it.
  }
  // Not waited for: Firefox asks the user first.
  unawaited(keepWebStorage());
}

/// Asks the browser not to delete the events when it is short of space. It
/// may refuse at first and agree once the site has been used more, so this
/// is asked again when an event is made or brought in.
Future<void> keepWebStorage() async {
  if (webStorageKept ?? false) return;
  try {
    webStorageKept =
        (await web.window.navigator.storage.persist().toDart).toDart;
  } catch (error, stack) {
    webStorageKept = false;
    Diagnostics.record(
      'request persistent storage',
      'failed; the browser may evict events',
      error: error,
      stack: stack,
    );
  }
  webStorage._changed();
}

/// Tries to store whatever is waiting and waits for the browser's answer.
/// True when everything is stored.
Future<bool> flushWebStorage() => _files.flush();

/// Whether a change has not been stored yet, or was refused: closing the
/// tab now would lose it.
bool get webStoragePending => !_files.allStored;

/// Whether the browser is refusing to store anything.
bool get webStorageRefusing => _files.anyRefused;

/// Whether every save to the event at [path] is stored. SQLite answers at
/// once in the browser and the change is stored just afterwards.
bool eventFileStored(String path) => _files.isStored(path);

/// Whether the browser refused to store the last changes to [path]. They
/// are kept in this tab and tried again.
bool eventFileRefused(String path) => _files.refusal(path) != null;

/// Every event kept in this browser, listed on the start screen or not.
List<String> storedEventPaths() => [
  for (final path in _files.paths)
    if (path.startsWith('/events/') && path.endsWith('.meow')) path,
];

bool eventFileExists(String path) => _files.xAccess(path, 0) != 0;

/// Removes a stored file; a missing file is not an error.
void deleteEventFile(String path) {
  if (eventFileExists(path)) _files.xDelete(path, 0);
}

/// Stored names are already canonical: there are no links in IndexedDB.
String? resolveEventPath(String path) => eventFileExists(path) ? path : null;

bool sameEventFile(String a, String b) => a == b;

/// Stored events cannot be moved from under the app.
String? eventFileIdentity(String path) =>
    eventFileExists(path) ? 'stored' : null;

bool eventFolderReachable(String path) => true;

/// Nothing but this tab writes to a stored event, and nothing is left to
/// replay into one: a save and its journal are stored together.
String? eventFileStamp(String path) => null;
bool eventFileWritable(String path) => true;
String? folderDevice(String path) => null;
int waitingSaves(String path) => 0;
T readEventBytes<T>(Uint8List bytes, T Function(CommonDatabase db) read) =>
    throw UnsupportedError('Only this tab writes here.');

class HeldEventFile {
  HeldEventFile(String path);
  Uint8List read() => throw UnsupportedError('There is no file to read.');
  void close() {}
}

/// Opens a stored event to look at it without changing it.
CommonDatabase openEventForReading(String path) =>
    _sqlite3.open(path, mode: OpenMode.readOnly);

/// A name for a short-lived copy, such as a snapshot being downloaded.
String scratchEventPath() =>
    '/scratch/${DateTime.now().microsecondsSinceEpoch}.meow';

/// The bytes of a stored file, or null when there is none.
Uint8List? readEventFile(String path) {
  if (!eventFileExists(path)) return null;
  final file = _files
      .xOpen(Sqlite3Filename(path), SqlFlag.SQLITE_OPEN_READONLY)
      .file;
  try {
    final bytes = Uint8List(file.xFileSize());
    if (bytes.isNotEmpty) file.xRead(bytes, 0);
    return bytes;
  } finally {
    file.xClose();
  }
}

/// Gives a finished file its name.
void publishEventFile(String staging, String path) {
  writeEventFile(path, readEventFile(staging)!);
  deleteEventFile(staging);
}

/// Replaces a stored file's contents with [bytes].
void writeEventFile(String path, List<int> bytes) {
  final file = _files
      .xOpen(
        Sqlite3Filename(path),
        SqlFlag.SQLITE_OPEN_CREATE | SqlFlag.SQLITE_OPEN_READWRITE,
      )
      .file;
  try {
    file.xTruncate(0);
    file.xWrite(bytes is Uint8List ? bytes : Uint8List.fromList(bytes), 0);
  } finally {
    file.xClose();
  }
}

/// History snapshots are stored zlib-compressed, as on desktop; the browser
/// has no dart:io zlib.
List<int> zlibEncode(List<int> bytes) => const ZLibEncoder().encodeBytes(bytes);

List<int> zlibDecode(List<int> bytes) => const ZLibDecoder().decodeBytes(bytes);
