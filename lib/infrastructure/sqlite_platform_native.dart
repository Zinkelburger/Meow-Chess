import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:sqlite3/common.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as native;

import 'publish_file.dart';

CommonSqlite3 get sqlite3 => native.sqlite3;

bool eventFileExists(String path) => File(path).existsSync();

/// Removes a file SQLite created; a missing file is not an error.
void deleteEventFile(String path) {
  final file = File(path);
  if (file.existsSync()) file.deleteSync();
}

/// The file's canonical name with symlinks resolved, or null when it is gone.
String? resolveEventPath(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return null;
  }
}

/// Whether two existing names are the same file, such as through a hard link.
bool sameEventFile(String a, String b) {
  try {
    return FileSystemEntity.identicalSync(a, b);
  } on FileSystemException {
    // Journal creation/removal and external renames can race a stat.
    return false;
  }
}

/// A name for a short-lived copy, such as a snapshot being downloaded.
String scratchEventPath() => p.join(
  Directory.systemTemp.path,
  'meow-$pid-${DateTime.now().microsecondsSinceEpoch}.meow',
);

/// Gives a finished file its name; an existing one is never replaced.
void publishEventFile(String staging, String path) =>
    publishFile(staging, path);

/// The bytes of a file, or null when there is none.
Uint8List? readEventFile(String path) {
  final file = File(path);
  return file.existsSync() ? file.readAsBytesSync() : null;
}

/// Opens an event to look at it without owning it. SQLite treats the file as
/// unchanging: it takes no locks, creates no recovery files beside it and
/// writes nothing, so reading a file can never alter or create one.
CommonDatabase openEventForReading(String path) {
  final uri = Uri.file(p.absolute(path));
  // SQLite accepts no host in a file: URI, so a share is `file:////host/…`.
  final name = uri.host.isEmpty
      ? uri.toString()
      : 'file:////${uri.host}${uri.path}';
  return native.sqlite3.open(
    '$name?mode=ro&immutable=1',
    mode: OpenMode.readOnly,
    uri: true,
  );
}

/// What tells the file now at [path] apart from any other: its device and
/// inode on Linux and macOS, so a different file that later takes the same
/// name is noticed. Null when nothing is there, or it cannot be reached.
/// Windows refuses to move, rename or delete a file SQLite has open, so
/// there being present is enough.
String? eventFileIdentity(String path) {
  if (Platform.isWindows || _stat == null) {
    return File(path).existsSync() ? 'present' : null;
  }
  return _withStat(
    path,
    (fields) => '${_device(fields)}:${fields.getUint64(8, Endian.host)}',
  );
}

/// st_dev then st_ino: two 64-bit fields on 64-bit Linux; on macOS a 32-bit
/// device, the mode and link count, then the 64-bit inode.
int _device(ByteData fields) => Platform.isMacOS
    ? fields.getInt32(0, Endian.host)
    : fields.getUint64(0, Endian.host);

T? _withStat<T>(String path, T Function(ByteData fields) read) =>
    using((arena) {
      // Far larger than struct stat on any supported platform (144 bytes).
      final buffer = arena<Uint8>(512);
      final name = path.toNativeUtf8(allocator: arena);
      if (_stat!(name, buffer) != 0) return null;
      return read(ByteData.sublistView(buffer.asTypedList(144)));
    });

/// The drive a folder is on, to notice that a USB stick's folder is now an
/// empty one on the laptop. Null where the system does not say.
String? folderDevice(String path) => Platform.isWindows || _stat == null
    ? null
    : _withStat(path, (fields) => '${_device(fields)}');

/// The size and last write of the file at [path], which change whenever any
/// program writes to it; null when it cannot be read. Metadata only: opening
/// and closing the file would release SQLite's locks on it.
String? eventFileStamp(String path) {
  if (Platform.isWindows || _stat == null) {
    final stat = FileStat.statSync(path);
    return stat.type == FileSystemEntityType.notFound
        ? null
        : '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
  }
  // st_size and st_mtim, on x86-64 and ARM64 alike.
  final (size, time) = Platform.isMacOS ? (96, 48) : (48, 88);
  return _withStat(
    path,
    (fields) =>
        '${fields.getInt64(size, Endian.host)}:'
        '${fields.getInt64(time, Endian.host)}.'
        '${fields.getInt64(time + 8, Endian.host)}',
  );
}

/// Whether this account may write to the file at [path]. Only for a file
/// that is not open here, for the reason at [eventFileStamp].
bool eventFileWritable(String path) {
  try {
    File(path).openSync(mode: FileMode.append).closeSync();
    return true;
  } on FileSystemException {
    return false;
  }
}

/// The bytes of an event file that stays open here. The handle is given
/// back for the caller to close only after SQLite has closed the file.
class HeldEventFile {
  HeldEventFile(String path) : _file = File(path).openSync();
  final RandomAccessFile _file;

  Uint8List read() {
    _file.setPositionSync(0);
    return _file.readSync(_file.lengthSync());
  }

  void close() => _file.closeSync();
}

/// Runs [read] on the event whose file holds [bytes], without a file.
T readEventBytes<T>(Uint8List bytes, T Function(CommonDatabase db) read) {
  final files = InMemoryFileSystem(name: 'meow-bytes');
  // Marked as not using a recovery file, which there is no room for here.
  if (bytes.length > 19) bytes[18] = bytes[19] = 1;
  files
      .xOpen(
        Sqlite3Filename('/event'),
        SqlFlag.SQLITE_OPEN_READWRITE | SqlFlag.SQLITE_OPEN_CREATE,
      )
      .file
      .xWrite(bytes, 0);
  native.sqlite3.registerVirtualFileSystem(files);
  try {
    final db = native.sqlite3.open('/event', vfs: files.name);
    try {
      return read(db);
    } finally {
      db.close();
    }
  } finally {
    native.sqlite3.unregisterVirtualFileSystem(files);
  }
}

/// How many saves wait in the recovery file (WAL) at [path], to be replayed
/// when its event is opened: the frames that end a transaction, up to the
/// first left over from an earlier use of the file. Zero when it is absent
/// or empty.
int waitingSaves(String path) {
  final file = File(path);
  if (!file.existsSync() || file.lengthSync() < 32) return 0;
  final bytes = file.readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  final magic = data.getUint32(0);
  if (magic != 0x377f0682 && magic != 0x377f0683) return 0;
  final page = data.getUint32(8);
  if (page < 512) return 0;
  var saves = 0;
  for (var at = 32; at + 24 + page <= bytes.length; at += 24 + page) {
    if (data.getUint64(at + 8) != data.getUint64(16)) break;
    if (data.getUint32(at + 4) != 0) saves++;
  }
  return saves;
}

/// stat(2), or null where the C library does not export it under a name
/// known here; identity then falls back to the file being present.
final int Function(Pointer<Utf8>, Pointer<Uint8>)? _stat = () {
  if (!Platform.isLinux && !Platform.isMacOS) return null;
  // Intel macOS keeps the 64-bit-inode layout under its own symbol.
  for (final symbol in [if (Platform.isMacOS) r'stat$INODE64', 'stat']) {
    try {
      return DynamicLibrary.process().lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Uint8>),
        int Function(Pointer<Utf8>, Pointer<Uint8>)
      >(symbol);
    } on ArgumentError {
      // glibc before 2.33 has no stat symbol.
    }
  }
  return null;
}();

/// Whether the folder holding [path] can still be reached: false when a USB
/// stick or network share has gone, true when only the file itself has.
bool eventFolderReachable(String path) {
  try {
    return Directory(p.dirname(path)).existsSync();
  } on FileSystemException {
    return false;
  }
}

/// SQLite's own sync has put each commit on disk before a save returns, and
/// a refused write fails the save itself.
bool eventFileStored(String path) => true;
bool eventFileRefused(String path) => false;

/// History snapshots are stored zlib-compressed.
List<int> zlibEncode(List<int> bytes) => zlib.encode(bytes);

List<int> zlibDecode(List<int> bytes) => zlib.decode(bytes);
