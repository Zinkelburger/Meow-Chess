import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'package:sqlite3/common.dart';
import 'package:path/path.dart' as p;
import '../application/diagnostics.dart';
import '../application/event_repository.dart';
import '../application/full_path.dart';
import '../domain/history.dart';
import '../domain/model.dart';
import 'publish_file.dart';
import 'sqlite_platform.dart';

/// An event at a glance, read without decoding the whole of it.
typedef EventSummary = ({
  String name,
  int revision,
  int players,

  /// The latest round paired in any section.
  int rounds,

  /// When it was last saved, as History writes it.
  String? lastSaved,
});

/// What a copy of an event is compared with before it counts.
typedef _Expected = ({Event event, String? states, bool every});

/// One owned connection per event. Foreign keys and FULL synchronous commits
/// protect acknowledged results; snapshots are produced by SQLite, never raw WAL copies.
class SqliteEventRepository implements EventRepository {
  /// The version of the file format, kept in SQLite's `user_version`. Every
  /// build refuses a file with a higher number than its own, so it goes up
  /// whenever a build starts saving anything an earlier build would drop or
  /// misread (docs/ARCHITECTURE.md, "File format version").
  ///
  /// 1: the first release. 2: history as a graph of saved states. 3: no
  /// change to the tables; stops releases up to 1.4.0, which rewrite a whole
  /// event from the fields they know, from opening later files. 4: no change
  /// to the tables; stops 1.5 dropping what 1.6 saves (the play-up limit,
  /// rounds not announced yet, registration notes dealt with).
  ///
  /// `test/infrastructure/stored_fields_test.dart` lists what each version
  /// stores and fails when the model gains anything not listed there.
  static const schemaVersion = 4;

  /// For tests: read the event back after every save and compare it with
  /// what was saved. Only in debug builds; a release never pays for it.
  static bool debugVerifyWrites = true;

  /// For tests: leave saves in the recovery file, as a crash between a save
  /// and its checkpoint does.
  static bool debugLeaveInRecoveryFile = false;

  /// For tests: a setting of the open connection, such as `synchronous`.
  Object? debugPragma(String name) =>
      _db.select('PRAGMA $name').first.values.first;

  SqliteEventRepository(String path)
    : _path = path,
      _created = path == ':memory:' || !eventFileExists(path),
      _openNotice = _setAsideLeftover(path),
      _db = _open(path) {
    try {
      // Until the event is known to be whole, closing it changes nothing. An
      // empty recovery file goes, so a refused event leaves nothing behind.
      _keepRecoveryFile(_db, waitingSaves('$path-wal') > 0);
      _db.execute('PRAGMA foreign_keys = ON');
      _db.execute('PRAGMA busy_timeout = 1000');
      _db.execute('PRAGMA locking_mode = EXCLUSIVE');
      final version =
          _db.select('PRAGMA user_version').first.values.first as int;
      if (version > schemaVersion) throw _newerVersion;
      // Merely choosing a file must not migrate an unrelated or damaged
      // database. These reads happen before persistent journal/schema changes;
      // exclusive locking mode retains their locks until ownership is acquired.
      Event? current;
      if (!_created) {
        _validateSchema(_db, version);
        current = _readWhole(
          _db,
          version,
          notice: (text, {differs = false}) {
            _openNotice = text;
            _differsFromHistory = differs;
          },
        );
        _known = current;
        _stored = current == null ? null : _Rows(current);
      }
      _keepRecoveryFile(_db, false);
      try {
        _db.execute('PRAGMA journal_mode = WAL');
      } on SqliteException catch (error) {
        // Only a refused sibling file justifies the fallback; anything else,
        // such as another program holding the file, is reported instead.
        if (!_siblingRefused(error)) rethrow;
        // WAL (and every rollback journal mode) creates a sibling file next to
        // this one. A macOS App Sandbox grant for a single externally-chosen
        // file does not cover creating that new filename in its folder, so
        // fall back to an in-memory journal, which stays within the file
        // already granted. A crash mid-commit can then damage the file.
        _db.execute('PRAGMA journal_mode = MEMORY');
        _crashProtected = false;
        Diagnostics.record(
          'open event',
          'crash protection unavailable',
          error: error,
          context: {'path': path},
        );
      }
      _db.execute('PRAGMA synchronous = FULL');
      // Taken even when there is nothing to write: this is what makes the
      // event ours, so a second window or program is refused.
      _db.execute('BEGIN EXCLUSIVE');
      // A file already in this format is opened without being rewritten.
      if (_created || version != schemaVersion) {
        _db.execute(_schema);
        if (version == 1) {
          // Version 1 kept only the last 100 undo snapshots, which cannot be
          // arranged into a graph; history starts from the state the file is in.
          _db.execute(
            'ALTER TABLE audit ADD COLUMN node INTEGER REFERENCES node(id)',
          );
          if (current != null) {
            _db.execute(
              'INSERT INTO audit(revision,action,timestamp,node) VALUES(?,?,?,?)',
              [
                current.revision,
                'Start history graph',
                _now(),
                _addNode(_db, null, 'Earlier changes', current),
              ],
            );
          }
          _db.execute('UPDATE audit SET before_state=NULL');
        }
        _db.execute('CREATE INDEX IF NOT EXISTS audit_node ON audit(node)');
        _db.execute('PRAGMA user_version = $schemaVersion');
      }
      _db.execute('COMMIT');
      _checkpoint();
      if (_path != ':memory:') {
        _ownershipPath = resolveEventPath(_path);
        _identity = eventFileIdentity(_path);
        _rememberFile();
        _owners.add(this);
      }
    } catch (error) {
      _db.close();
      final busy =
          error is SqliteException &&
          (error.resultCode == 5 || error.resultCode == 6);
      // A file this constructor created must not stay behind as an empty or
      // half-initialized event. A busy file belongs to whoever created it.
      if (_created && path != ':memory:' && !busy) {
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          try {
            deleteEventFile('$path$suffix');
          } on FileSystemException {
            // The original failure is the one worth reporting.
          }
        }
      }
      if (error is SqliteException) {
        throw _openFailure(error, path, created: _created) ?? error;
      }
      rethrow;
    }
  }
  static final _owners = <SqliteEventRepository>{};

  static const _newerVersion = TournamentException(
    'This event was created by a newer version of Meow Chess. Update this '
    'copy of Meow Chess to open it.',
  );

  static const _schema =
      '''CREATE TABLE IF NOT EXISTS event (id TEXT PRIMARY KEY, revision INTEGER NOT NULL, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS player (id TEXT PRIMARY KEY, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS section (id TEXT PRIMARY KEY, ordinal INTEGER NOT NULL, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS membership (section_id TEXT REFERENCES section(id), player_id TEXT UNIQUE REFERENCES player(id), ordinal INTEGER NOT NULL, PRIMARY KEY(section_id,player_id));
CREATE TABLE IF NOT EXISTS round (section_id TEXT REFERENCES section(id), number INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY(section_id,number));
CREATE TABLE IF NOT EXISTS game (id TEXT PRIMARY KEY, section_id TEXT, round_number INTEGER, white_id TEXT REFERENCES player(id), black_id TEXT REFERENCES player(id), data TEXT NOT NULL, CHECK(white_id != black_id), FOREIGN KEY(section_id,round_number) REFERENCES round(section_id,number));
CREATE TABLE IF NOT EXISTS bye (section_id TEXT, round_number INTEGER, player_id TEXT REFERENCES player(id), data TEXT NOT NULL, PRIMARY KEY(section_id,round_number,player_id), FOREIGN KEY(section_id,round_number) REFERENCES round(section_id,number));
CREATE TABLE IF NOT EXISTS node (id INTEGER PRIMARY KEY, parent INTEGER REFERENCES node(id), action TEXT NOT NULL, timestamp TEXT NOT NULL, state BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS audit (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, action TEXT NOT NULL, timestamp TEXT NOT NULL, node INTEGER REFERENCES node(id));
CREATE TABLE IF NOT EXISTS preference (key TEXT PRIMARY KEY, value TEXT NOT NULL);''';

  static CommonDatabase _open(String path) {
    try {
      return sqlite3.open(path);
    } on SqliteException catch (error) {
      throw _openFailure(error, path, created: !eventFileExists(path)) ?? error;
    }
  }

  /// SQLITE_PERM, SQLITE_READONLY, SQLITE_IOERR, SQLITE_CANTOPEN and
  /// SQLITE_AUTH: the journal's sibling file could not be created.
  static bool _siblingRefused(SqliteException error) =>
      const {3, 8, 10, 14, 23}.contains(error.resultCode);

  /// Plain wording for SQLite failures a director can act on.
  static TournamentException? _openFailure(
    SqliteException error,
    String path, {
    required bool created,
  }) {
    const readOnly = TournamentException(
      'This event file is read-only. Check its permissions, or copy it to a folder you can save files in.',
    );
    switch (error.resultCode) {
      case 5 || 6: // SQLITE_BUSY, SQLITE_LOCKED
        return const TournamentException(
          'This event is open in another window or program. Close it there first.',
        );
      case 26: // SQLITE_NOTADB
        return const TournamentException(
          'This file is not a Meow-Chess event. If it was one, it has been '
          'damaged: open your newest backup copy.',
        );
      case 11: // SQLITE_CORRUPT
        return EventFileDamaged();
      // SQLITE_IOERR: what a read-only file gives when its lock is refused.
      case 10 when !created && !eventFileWritable(path):
        return readOnly;
      case 14 || 8 when created: // SQLITE_CANTOPEN, SQLITE_READONLY
        return const TournamentException(
          'Meow-Chess cannot create a file in this folder. Choose a folder you can save files in.',
        );
      // SQLITE_CANTOPEN, or SQLITE_READONLY_DIRECTORY: an event saved with
      // crash protection needs its recovery file beside it, which the folder
      // (or the macOS App Sandbox) refused.
      case 14:
      case 8 when error.extendedResultCode == 1544:
        return const TournamentException(
          'Meow-Chess could not create this event\'s recovery file next to it, so it cannot open the event safely. Check that you can save files in the event\'s folder.',
        );
      case 8: // SQLITE_READONLY
        return readOnly;
    }
    return null;
  }

  /// False when the folder refused SQLite's recovery file and commits use an
  /// in-memory journal, which a crash or power loss mid-commit can corrupt.
  bool get crashProtected => _crashProtected;
  bool _crashProtected = true, _closed = false;

  /// Whether closing [db] leaves its recovery file as it is instead of
  /// moving it into the event file (SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE).
  static void _keepRecoveryFile(CommonDatabase db, bool keep) =>
      db.config.setIntConfig(1006, keep ? 1 : 0);

  /// Saves waiting in a recovery file are replayed when the event is opened.
  /// That is right after a crash, but not when an older copy has been put in
  /// the event's place since: the newer pages would be mixed into it. When
  /// the file on its own is a whole event and the waiting saves do not
  /// follow from it, they are set aside under another name, and the
  /// director is told.
  static String? _setAsideLeftover(String path) {
    final leftover = '$path-wal';
    if (path == ':memory:' || !eventFileExists(path)) return null;
    final saves = waitingSaves(leftover);
    if (saves == 0 || _ownerOf(path) != null) return null;
    ({int id, String text})? last(CommonDatabase db, [int? id]) {
      final row = db
          .select(
            'SELECT id,revision,action,timestamp FROM audit '
            '${id == null ? '' : 'WHERE id=$id '}ORDER BY id DESC LIMIT 1',
          )
          .firstOrNull;
      return row == null
          ? null
          : (id: row['id'] as int, text: '${row.values.skip(1)}');
    }

    /// Runs [read] when the whole event in [db] is sound; null otherwise.
    T? whole<T>(CommonDatabase db, T Function() read) {
      try {
        final version =
            db.select('PRAGMA user_version').first.values.first as int;
        _validateSchema(db, version);
        var differed = false;
        final event = _readWhole(
          db,
          version,
          notice: (_, {differs = false}) => differed = differs,
        );
        return event == null || differed ? null : read();
      } on SqliteException catch (error) {
        if (error.resultCode == 5 || error.resultCode == 6) rethrow;
        return null;
      } on TournamentException {
        return null;
      }
    }

    CommonDatabase? db;
    try {
      // The file as it is without the waiting saves.
      db = openEventForReading(path);
      final alone = whole(db, () => last(db!));
      db.close();
      db = null;
      // A crash can leave the file half written; the saves complete it.
      if (alone == null) return null;
      // With them, but without writing anything.
      db = sqlite3.open(path);
      _keepRecoveryFile(db, true);
      db.execute('PRAGMA locking_mode = EXCLUSIVE');
      final follows = whole(
        db,
        () =>
            last(db!, alone.id)?.text == alone.text &&
            last(db)!.id - alone.id <= saves,
      );
      if (follows ?? false) return null;
    } on SqliteException {
      // Open elsewhere, or unreadable: opening it says so.
      return null;
    } finally {
      db?.close();
    }
    final now = DateTime.now().toIso8601String().replaceAll(
      RegExp('[^0-9T]'),
      '',
    );
    final aside = '$leftover-set-aside-${now.substring(0, 15)}';
    File(leftover).renameSync(aside);
    Diagnostics.record(
      'open event',
      'set aside a recovery file from another copy',
      context: {'path': path, 'aside': aside, 'saves': saves},
    );
    return 'A recovery file beside this event was left by a different copy of '
        'it, so it was not used. It was kept as ${p.basename(aside)}. Check '
        'that the latest round and results here are the ones you expect.';
  }

  /// The event in [db], once the whole file has been found sound: SQLite's
  /// own check of every page and index, no row that refers to a missing one,
  /// and an event that can be read. Throws [EventFileDamaged] otherwise. Null
  /// when no event has been saved in it yet.
  ///
  /// The tables are then compared with the newest saved state in the history,
  /// which is compressed with a checksum and so vouches for itself. A
  /// difference is reported ([notice]) but not refused: no release is known
  /// to leave one in a healthy file, but a later change in how an old field
  /// is read could, and a director must never be kept out of a sound event.
  static Event? _readWhole(
    CommonDatabase db,
    int version, {
    void Function(String text, {bool differs})? notice,
  }) {
    Event? event;
    Object? cause;
    var empty = false;
    try {
      empty =
          db.select('SELECT 1 FROM event').isEmpty &&
          db.select('SELECT 1 FROM audit LIMIT 1').isEmpty;
      if (!_sound(db)) {
        cause = 'check failed';
      } else if (empty) {
        return null;
      } else {
        event = _read(db);
      }
    } on SqliteException catch (error) {
      // Damaged content is SQLITE_CORRUPT or SQLITE_ERROR; a file that is
      // busy or cannot be reached is not damaged.
      if (!const {1, 11, 26}.contains(error.resultCode)) rethrow;
      cause = error;
    } catch (error) {
      cause = error;
    }
    if (version < 2) {
      // The first releases kept no saved states to compare with.
      if (event != null) return event;
    } else if (event != null) {
      final head = _headOf(db);
      if (head == null) return event;
      final saved = _stateAt(db, head);
      if (saved == null) {
        Diagnostics.record('open event', 'newest history state unreadable');
        notice?.call(
          'The newest point in this event\'s history cannot be read, so the '
          'file may be damaged. Save a copy on another drive, and check the '
          'pairings and standings against your paper.',
        );
        return event;
      }
      if (_difference(event, saved, version) case final where?) {
        Diagnostics.record(
          'open event',
          'differs from the newest history state',
          context: {'where': where, 'revision': event.revision},
        );
        final backup = _lastBackup(db);
        notice?.call(
          'This file does not show what was last saved in its own history: '
          '$where. It may have been damaged. Check that against your paper '
          'before going on, or go back to the last save'
          '${backup == null ? '' : ', or open the last backup ($backup)'}.',
          differs: true,
        );
      }
      return event;
    }
    Diagnostics.record('open event', 'refused as damaged', error: cause);
    throw EventFileDamaged(
      revision: _newestState(db)?.revision,
      backup: _lastBackup(db),
    );
  }

  /// SQLite's check of every page and index, then of every reference.
  static bool _sound(CommonDatabase db) =>
      db.select('PRAGMA integrity_check(1)').first.values.first == 'ok' &&
      db.select('PRAGMA foreign_key_check').isEmpty;

  /// Where the tables ([event]) hold something else than the history last
  /// saved, in a director's words; null when they agree.
  static String? _difference(Event event, Event saved, int version) {
    // Key order says nothing, so it is not compared.
    Object? sorted(Object? value) => switch (value) {
      final Map<dynamic, dynamic> map => {
        for (final key in map.keys.cast<String>().toList()..sort())
          key: sorted(map[key]),
      },
      final List<dynamic> list => [for (final item in list) sorted(item)],
      _ => value,
    };
    Map<String, String> parts(Event e) {
      final json = e.toJson()
        ..removeWhere((key, _) => computerEventFields.contains(key))
        // A practice copy stays one when it goes back in its history.
        ..remove('practice');
      if (version < 4) {
        // Release 1.5 could open a 1.6.0 file, and dropped these from the
        // tables when only a backup folder was changed.
        json.remove('playUpLimit');
        for (final player in json['players'] as List) {
          (player as Map).remove('noteHandled');
        }
        for (final section in json['sections'] as List) {
          (section as Map).remove('roundsUnset');
        }
      }
      final sections = json.remove('sections') as List;
      return {
        'the players': jsonEncode(sorted(json.remove('players'))),
        for (final section in sections.cast<Json>()) ...{
          for (final round in section.remove('rounds') as List)
            '${section['name']} round ${(round as Map)['number']}': jsonEncode(
              sorted(round),
            ),
          'the settings or players of ${section['name']}': jsonEncode(
            sorted(section),
          ),
        },
        'the event details': jsonEncode(sorted(json)),
      };
    }

    final now = parts(event), then = parts(saved);
    final where = [
      for (final part in {...then.keys, ...now.keys})
        if (now[part] != then[part]) part,
    ];
    if (where.isEmpty) return null;
    return where.length < 4
        ? where.join(', ')
        : '${where.take(3).join(', ')} and ${where.length - 3} more';
  }

  /// The state saved at [node], or null when it cannot be read.
  static Event? _stateAt(CommonDatabase db, int node) {
    try {
      final row = db.select('SELECT state FROM node WHERE id=?', [
        node,
      ]).firstOrNull;
      return row == null ? null : _decodeState(row['state'] as List<int>);
    } catch (_) {
      return null;
    }
  }

  static Event _decodeState(List<int> state) =>
      Event.decode(utf8.decode(zlibDecode(state)));

  /// The newest state that can still be read from a damaged file: the one
  /// the event was at, or else the latest saved before it.
  static Event? _newestState(CommonDatabase db) {
    try {
      if (_headOf(db) case final head?) {
        if (_stateAt(db, head) case final event?) return event;
      }
    } catch (_) {
      // The log itself is damaged; the states may not be.
    }
    try {
      final newest = db.select('SELECT MAX(id) FROM node').first.values.first;
      for (var id = (newest ?? 0) as int, n = 0; id > 0 && n < 50; id--, n++) {
        if (_stateAt(db, id) case final event?) return event;
      }
    } catch (_) {
      // Nothing can be read.
    }
    return null;
  }

  /// Where the last backup of the event in [db] is, if it is still there.
  static String? _lastBackup(CommonDatabase db) {
    try {
      final path = (_preference(db, 'lastBackup') ?? '')
          .split('|')
          .elementAtOrNull(1);
      return path != null && eventFileExists(path) ? path : null;
    } catch (_) {
      return null;
    }
  }

  static String? _preference(CommonDatabase db, String key) =>
      db.select('SELECT value FROM preference WHERE key=?', [
            key,
          ]).firstOrNull?['value']
          as String?;

  /// Writes the event in the damaged file at [path], as it was last saved,
  /// to a new file at [destination], with its history when the file is sound
  /// enough to copy. The damaged file is only read.
  static void recover(String path, String destination) {
    if (eventFileExists(destination) || ownsPath(destination)) {
      throw const TournamentException(
        'Choose a new name for the recovered event.',
      );
    }
    final staging =
        '$destination.${DateTime.now().microsecondsSinceEpoch}.partial';
    final db = openEventForReading(path);
    try {
      final event = _newestState(db);
      if (event == null) {
        throw const TournamentException(
          'Nothing could be recovered from this file. Open your newest backup copy.',
        );
      }
      var copied = false;
      try {
        if (db.select('PRAGMA integrity_check(1)').first.values.first == 'ok') {
          db.execute('VACUUM INTO ?', [staging]);
          final copy = sqlite3.open(staging);
          try {
            copy.execute('BEGIN');
            _writeAll(copy, _Rows(event));
            copy.execute('COMMIT');
            copied = _sound(copy);
          } finally {
            copy.close();
          }
        }
      } catch (error) {
        Diagnostics.record(
          'recover event',
          'history not copied',
          error: error,
          context: {'path': path},
        );
      }
      if (!copied) {
        deleteEventFile(staging);
        _writeWithoutHistory(staging, event);
      }
      publishEventFile(staging, destination);
    } finally {
      db.close();
      deleteEventFile(staging);
    }
  }

  /// Moves every committed page from the recovery file (the WAL) into the
  /// event file and empties the recovery file. After each save the .meow on
  /// its own is therefore complete, and nothing is left beside it that SQLite
  /// could later replay over a different file given the same name, such as a
  /// backup copied over the event after a crash. The commit is already durable
  /// in the WAL; failing here only postpones that.
  ///
  /// SQLite reports a checkpoint it could not finish as a busy row, not an
  /// error, so the row is checked: the WAL beside the .meow then still
  /// matters, and Diagnostics should say so.
  void _checkpoint() {
    if (debugLeaveInRecoveryFile) return;
    try {
      final rows = _db.select('PRAGMA wal_checkpoint(TRUNCATE)');
      final busy = rows.isEmpty ? 0 : rows.first.values.first;
      if (busy != 0) {
        Diagnostics.record(
          'checkpoint event',
          'busy',
          context: {'path': _path},
        );
      }
    } on SqliteException catch (error) {
      Diagnostics.record(
        'checkpoint event',
        'failed',
        error: error,
        context: {'path': _path},
      );
    }
  }

  /// Checks active databases and their journals using metadata only. Opening
  /// and then closing a raw file descriptor could release this process's
  /// POSIX SQLite locks, even if the descriptor was opened just for inspection.
  static bool ownsPath(String path) {
    // An external move/delete must not prevent inspecting other owners.
    String? resolved(String filename) => resolveEventPath(filename);

    final absolute = p.normalize(p.absolute(path));
    final target = resolved(path);
    for (final owner in _owners) {
      final paths = {
        p.normalize(p.absolute(owner._path)),
        if (owner._ownershipPath case final String original) original,
        if (resolved(owner._path) case final String canonical) canonical,
      };
      for (final base in paths) {
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          final candidate = '$base$suffix';
          if (p.equals(absolute, candidate) ||
              (target != null && p.equals(target, candidate))) {
            return true;
          }
          if (target != null && sameEventFile(target, candidate)) return true;
        }
      }
    }
    return false;
  }

  final bool _created;
  final String _path;

  /// The event file as it was given when opened; `:memory:` for none.
  String get path => _path;
  String? _ownershipPath;

  /// What identified the file when it was opened ([eventFileIdentity]).
  String? _identity;

  String? _openNotice;
  @override
  String? get openNotice => _openNotice;

  bool _differsFromHistory = false;
  @override
  bool get differsFromHistory => _differsFromHistory;

  /// The file's size and time, and [_fingerprint], as this connection last
  /// left it.
  String? _stamp, _print;

  /// Set once another program is found to have written over the file. Its
  /// pages are then no longer the ones this connection knows, and saving
  /// would leave a mixture of both.
  bool _overwritten = false;
  @override
  String? get keptCopy => _keptCopy;
  String? _keptCopy;
  HeldEventFile? _held;

  /// Under this preference each write leaves a number no other write has.
  static const _markKey = 'file-mark';
  static final _random = Random();

  void _mark() {
    if (_stamp == null) return;
    _db.execute(
      'INSERT INTO preference VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
      [_markKey, '${_random.nextInt(1 << 31)}-${_random.nextInt(1 << 31)}'],
    );
  }

  static String _fingerprint(CommonDatabase db) => db
      .select(
        'SELECT (SELECT value FROM preference WHERE key=?),'
        '(SELECT COUNT(*) FROM preference),(SELECT MAX(id) FROM audit),'
        '(SELECT MAX(id) FROM node),(SELECT revision FROM event)',
        [_markKey],
      )
      .first
      .values
      .join('|');

  /// The file has changed and could not be read to see how. Its old stamp is
  /// kept through saves, so the next look reads it again.
  bool _undecided = false;

  /// For tests: reading the event file fails, as when its drive stumbles.
  bool debugFailToRead = false;

  void _rememberFile() {
    if (!_undecided) _stamp = eventFileStamp(_path);
    _print = _stamp == null ? null : _fingerprint(_db);
  }

  /// Looks whether another program has written over the event file since
  /// this connection last did: a sync client, or an older copy dropped on
  /// it. The size and time are enough while they are unchanged. When they
  /// have changed the content decides, so a program that only touched the
  /// file stops nothing.
  bool _writtenOver() {
    if (_overwritten) return true;
    if (_stamp == null || _closed) return false;
    final now = eventFileStamp(_path);
    if (now == null || now == _stamp) return false;
    // Another file under the name; this one is still written to by itself.
    if (eventFileIdentity(_path) != _identity) return false;
    switch (_contentAsLeft()) {
      case true:
        _stamp = now;
        _undecided = false;
        return false;
      case null:
        // Nothing is known from a file that could not be read, so nothing is
        // concluded: a save goes on, and the next look tries again.
        _undecided = true;
        return false;
      case false:
    }
    _overwritten = true;
    Diagnostics.record(
      'event file',
      'written over by another program',
      context: {'path': _path, 'revision': _known?.revision},
    );
    _keepWork();
    return true;
  }

  /// Whether the file holds what this connection last left in it; null when
  /// it could not be read. Read into memory, so a full or missing temporary
  /// folder has no part in the answer.
  bool? _contentAsLeft() {
    final Uint8List bytes;
    try {
      bytes = debugFailToRead
          ? throw const FileSystemException('For a test.')
          : (_held ??= HeldEventFile(_path)).read();
    } on FileSystemException catch (error) {
      Diagnostics.record(
        'event file',
        'changed, but could not be read',
        error: error,
        context: {'path': _path},
      );
      return null;
    }
    try {
      return readEventBytes(
        bytes,
        (db) => _fingerprint(db) == _print && _sound(db),
      );
    } on SqliteException catch (error) {
      // Read, and no longer a sound database; unless memory ran out.
      return error.resultCode == 7 ? null : false;
    }
  }

  /// Puts the event as last saved beside the file that was written over.
  void _keepWork() {
    final event = _known;
    if (event == null) return;
    final base = p.join(
      p.dirname(p.absolute(_path)),
      '${p.basenameWithoutExtension(_path)}-kept-r${event.revision}',
    );
    var copy = '$base.meow';
    for (var n = 2; eventFileExists(copy); n++) {
      copy = '$base-$n.meow';
    }
    try {
      backup(copy);
      _keptCopy = copy;
    } catch (error, stack) {
      Diagnostics.record(
        'keep event',
        'failed',
        error: error,
        stack: stack,
        context: {'path': copy},
      );
    }
  }

  /// Set when a save fails because the file's drive or folder has gone; a
  /// later save that succeeds clears it.
  bool _unreachable = false;

  @override
  EventFileProblem? checkFile() {
    if (_closed || _path == ':memory:') return null;
    if (_unreachable) return EventFileProblem.unreachable;
    if (_writtenOver()) return EventFileProblem.overwritten;
    if (eventFileRefused(_path)) return EventFileProblem.notStored;
    final now = eventFileIdentity(_path);
    if (now != null && now == _identity) return null;
    return now == null && !eventFolderReachable(_path)
        ? EventFileProblem.unreachable
        : EventFileProblem.moved;
  }

  @override
  String? driveOf(String folder) => folderDevice(folder);

  @override
  bool get stored => _path == ':memory:' || eventFileStored(_path);

  /// The repository that has [path] open in this process, if one does.
  static SqliteEventRepository? _ownerOf(String path) {
    final target = resolveEventPath(path) ?? p.normalize(p.absolute(path));
    for (final owner in _owners) {
      final held =
          resolveEventPath(owner._path) ??
          owner._ownershipPath ??
          p.normalize(p.absolute(owner._path));
      if (p.equals(target, held) || sameEventFile(target, held)) return owner;
    }
    return null;
  }

  /// The event stored at [path], read without opening it for writing: no
  /// file is created at a missing path, and the file is neither migrated nor
  /// changed in any other way. Null when there is no file or no event in it.
  /// Throws as opening does for a file that is not a readable event.
  static Event? peek(String path) {
    if (path == ':memory:' || !eventFileExists(path)) return null;
    // A second handle on a file this process has open could release its
    // locks when closed; the open event is already in memory.
    if (_ownerOf(path) case final owner?) return owner._known;
    final CommonDatabase db;
    try {
      db = openEventForReading(path);
    } on SqliteException catch (error) {
      throw _openFailure(error, path, created: false) ?? error;
    }
    try {
      final version =
          db.select('PRAGMA user_version').first.values.first as int;
      if (version > schemaVersion) throw _newerVersion;
      _validateSchema(db, version);
      return _read(db);
    } on SqliteException catch (error) {
      throw _openFailure(error, path, created: false) ?? error;
    } finally {
      db.close();
    }
  }

  /// What the event at [path] is and when it was last saved, read as [peek]
  /// reads: nothing is changed. Null when there is no event in it.
  static EventSummary? summary(String path) {
    if (path == ':memory:' || !eventFileExists(path)) return null;
    final owner = _ownerOf(path);
    final db = owner?._db ?? openEventForReading(path);
    try {
      final event = db
          .select("SELECT revision, json_extract(data, '\$.name') FROM event")
          .firstOrNull;
      if (event == null) return null;
      Object? one(String sql) => db.select(sql).firstOrNull?.values.first;
      return (
        name: event.values[1] as String,
        revision: event.values[0] as int,
        players: one('SELECT COUNT(*) FROM player') as int,
        rounds: (one('SELECT MAX(number) FROM round') ?? 0) as int,
        lastSaved:
            one('SELECT timestamp FROM audit ORDER BY id DESC LIMIT 1')
                as String?,
      );
    } finally {
      if (owner == null) db.close();
    }
  }

  static void _validateSchema(CommonDatabase db, int version) {
    const invalid = TournamentException(
      'This file is not a valid Meow-Chess event database.',
    );
    if (version < 1 || version > schemaVersion) throw invalid;
    final expected = {
      'event': ['id', 'revision', 'data'],
      'player': ['id', 'data'],
      'section': ['id', 'ordinal', 'data'],
      'membership': ['section_id', 'player_id', 'ordinal'],
      'round': ['section_id', 'number', 'data'],
      'game': [
        'id',
        'section_id',
        'round_number',
        'white_id',
        'black_id',
        'data',
      ],
      'bye': ['section_id', 'round_number', 'player_id', 'data'],
      'preference': ['key', 'value'],
      if (version >= 2)
        'node': ['id', 'parent', 'action', 'timestamp', 'state'],
    };
    final tables = db
        .select("SELECT name FROM sqlite_master WHERE type='table'")
        .map((row) => row['name'])
        .toSet();
    List<String> columns(String table) => [
      for (final row in db.select('PRAGMA table_info($table)'))
        row['name'] as String,
    ];
    for (final entry in expected.entries) {
      // Ordinary writes use positional INSERTs, so column order matters too.
      if (!tables.contains(entry.key) ||
          !_sameColumns(columns(entry.key), entry.value)) {
        throw invalid;
      }
    }
    final audit = columns('audit');
    final auditBase = ['id', 'revision', 'action', 'timestamp'];
    final legacyAudit = [...auditBase, 'before_state', 'undone'];
    if (!tables.contains('audit') ||
        (version == 1
            ? !_sameColumns(audit, legacyAudit)
            : !_sameColumns(audit, [...auditBase, 'node']) &&
                  !_sameColumns(audit, [...legacyAudit, 'node']))) {
      throw invalid;
    }
    if (db.select('SELECT id FROM event LIMIT 2').length > 1) throw invalid;
  }

  static bool _sameColumns(List<String> actual, List<String> expected) =>
      actual.length == expected.length &&
      actual.indexed.every((entry) => entry.$2 == expected[entry.$1]);

  /// SQLite may already have rolled back (for example after a failed COMMIT on
  /// a full disk); a second ROLLBACK would then mask the original error.
  void _rollback() {
    if (!_db.autocommit) _db.execute('ROLLBACK');
  }

  final CommonDatabase _db;

  /// The rows the stored event is saved as, so a save writes only the rows
  /// that differ. Dropped whenever a save fails, and then read back.
  _Rows? _stored;

  /// The event as last read or saved: what a copy is made from when the file
  /// itself can no longer be read.
  Event? _known;

  @override
  Event? load() {
    final event = _read(_db);
    _known = event;
    _stored = event == null ? null : _Rows(event);
    return event;
  }

  static Event? _read(CommonDatabase db) {
    final row = db.select('SELECT data FROM event').firstOrNull;
    if (row == null) return null;
    final j = jsonDecode(row['data'] as String) as Json;
    j['players'] = [
      for (final p in db.select('SELECT data FROM player ORDER BY rowid'))
        jsonDecode(p['data'] as String),
    ];
    j['sections'] = [
      for (final s in db.select('SELECT id,data FROM section ORDER BY ordinal'))
        {
          ...jsonDecode(s['data'] as String) as Json,
          'players': [
            for (final m in db.select(
              'SELECT player_id FROM membership WHERE section_id=? ORDER BY ordinal',
              [s['id']],
            ))
              m['player_id'],
          ],
          'rounds': [
            for (final r in db.select(
              'SELECT number,data FROM round WHERE section_id=? ORDER BY number',
              [s['id']],
            ))
              {
                ...jsonDecode(r['data'] as String) as Json,
                'games': [
                  for (final g in db.select(
                    'SELECT data FROM game WHERE section_id=? AND round_number=? ORDER BY rowid',
                    [s['id'], r['number']],
                  ))
                    jsonDecode(g['data'] as String),
                ],
                'byes': [
                  for (final b in db.select(
                    'SELECT data FROM bye WHERE section_id=? AND round_number=? ORDER BY rowid',
                    [s['id'], r['number']],
                  ))
                    jsonDecode(b['data'] as String),
                ],
              },
          ],
        },
    ];
    final e = Event.fromJson(j);
    validateEvent(e);
    return e;
  }

  /// The stored event's rows: the ones remembered from the last save when
  /// they are still the stored revision, otherwise read from the file.
  _Rows? _current() {
    final row = _db.select('SELECT id,revision FROM event').firstOrNull;
    if (row == null) return null;
    final stored = _stored;
    if (stored != null &&
        stored.id == row['id'] &&
        stored.revision == row['revision']) {
      return stored;
    }
    return _Rows(_read(_db)!);
  }

  /// Replaces every row with [rows].
  static void _writeAll(CommonDatabase db, _Rows rows) {
    for (final table in [
      'game',
      'bye',
      'round',
      'membership',
      'section',
      'player',
      'event',
    ]) {
      db.execute('DELETE FROM $table');
    }
    db.execute('INSERT INTO event VALUES(?,?,?)', [
      rows.id,
      rows.revision,
      rows.meta,
    ]);
    for (final MapEntry(key: id, value: data) in rows.players.entries) {
      db.execute('INSERT INTO player VALUES(?,?)', [id, data]);
    }
    for (final MapEntry(key: id, value: (ordinal, data))
        in rows.sections.entries) {
      db.execute('INSERT INTO section VALUES(?,?,?)', [id, ordinal, data]);
    }
    for (final MapEntry(key: (section, player), value: ordinal)
        in rows.membership.entries) {
      db.execute('INSERT INTO membership VALUES(?,?,?)', [
        section,
        player,
        ordinal,
      ]);
    }
    for (final MapEntry(key: (section, number), value: data)
        in rows.rounds.entries) {
      db.execute('INSERT INTO round VALUES(?,?,?)', [section, number, data]);
    }
    for (final MapEntry(key: (section, number), value: games)
        in rows.games.entries) {
      for (final MapEntry(key: id, value: (white, black, data))
          in games.entries) {
        db.execute('INSERT INTO game VALUES(?,?,?,?,?,?)', [
          id,
          section,
          number,
          white,
          black,
          data,
        ]);
      }
    }
    for (final MapEntry(key: (section, number), value: byes)
        in rows.byes.entries) {
      for (final MapEntry(key: player, value: data) in byes.entries) {
        db.execute('INSERT INTO bye VALUES(?,?,?,?)', [
          section,
          number,
          player,
          data,
        ]);
      }
    }
  }

  /// Saves [after] over [before], writing only the rows that differ: entering
  /// one result rewrites that game, not every player and game of the event.
  /// Players, games and byes are read back in the order they were inserted,
  /// so a change that reorders them (rather than adding at the end, changing
  /// in place or removing) rewrites everything instead.
  void _store(_Rows? before, _Rows after) {
    if (before == null || !before.keepsOrderIn(after)) {
      _writeAll(_db, after);
    } else {
      // Rows that refer to others go first when removing, last when adding.
      for (final MapEntry(key: round, value: games) in before.games.entries) {
        final kept = after.games[round];
        for (final id in games.keys) {
          if (kept == null || !kept.containsKey(id)) {
            _db.execute('DELETE FROM game WHERE id=?', [id]);
          }
        }
      }
      for (final MapEntry(key: round, value: byes) in before.byes.entries) {
        final kept = after.byes[round];
        for (final player in byes.keys) {
          if (kept == null || !kept.containsKey(player)) {
            _db.execute(
              'DELETE FROM bye WHERE section_id=? AND round_number=? AND player_id=?',
              [round.$1, round.$2, player],
            );
          }
        }
      }
      for (final round in before.rounds.keys) {
        if (!after.rounds.containsKey(round)) {
          _db.execute('DELETE FROM round WHERE section_id=? AND number=?', [
            round.$1,
            round.$2,
          ]);
        }
      }
      for (final member in before.membership.keys) {
        if (!after.membership.containsKey(member)) {
          _db.execute(
            'DELETE FROM membership WHERE section_id=? AND player_id=?',
            [member.$1, member.$2],
          );
        }
      }
      for (final id in before.sections.keys) {
        if (!after.sections.containsKey(id)) {
          _db.execute('DELETE FROM section WHERE id=?', [id]);
        }
      }
      for (final id in before.players.keys) {
        if (!after.players.containsKey(id)) {
          _db.execute('DELETE FROM player WHERE id=?', [id]);
        }
      }
      _db.execute('UPDATE event SET revision=?, data=? WHERE id=?', [
        after.revision,
        after.meta,
        after.id,
      ]);
      for (final MapEntry(key: id, value: data) in after.players.entries) {
        final old = before.players[id];
        if (old == null) {
          _db.execute('INSERT INTO player VALUES(?,?)', [id, data]);
        } else if (old != data) {
          _db.execute('UPDATE player SET data=? WHERE id=?', [data, id]);
        }
      }
      for (final MapEntry(key: id, value: row) in after.sections.entries) {
        final old = before.sections[id];
        if (old == null) {
          _db.execute('INSERT INTO section VALUES(?,?,?)', [
            id,
            row.$1,
            row.$2,
          ]);
        } else if (old != row) {
          _db.execute('UPDATE section SET ordinal=?, data=? WHERE id=?', [
            row.$1,
            row.$2,
            id,
          ]);
        }
      }
      for (final MapEntry(key: member, value: ordinal)
          in after.membership.entries) {
        final old = before.membership[member];
        if (old == null) {
          _db.execute('INSERT INTO membership VALUES(?,?,?)', [
            member.$1,
            member.$2,
            ordinal,
          ]);
        } else if (old != ordinal) {
          _db.execute(
            'UPDATE membership SET ordinal=? WHERE section_id=? AND player_id=?',
            [ordinal, member.$1, member.$2],
          );
        }
      }
      for (final MapEntry(key: round, value: data) in after.rounds.entries) {
        final old = before.rounds[round];
        if (old == null) {
          _db.execute('INSERT INTO round VALUES(?,?,?)', [
            round.$1,
            round.$2,
            data,
          ]);
        } else if (old != data) {
          _db.execute(
            'UPDATE round SET data=? WHERE section_id=? AND number=?',
            [data, round.$1, round.$2],
          );
        }
      }
      for (final MapEntry(key: round, value: games) in after.games.entries) {
        final had = before.games[round];
        for (final MapEntry(key: id, value: row) in games.entries) {
          final old = had?[id];
          if (old == null) {
            _db.execute('INSERT INTO game VALUES(?,?,?,?,?,?)', [
              id,
              round.$1,
              round.$2,
              row.$1,
              row.$2,
              row.$3,
            ]);
          } else if (old != row) {
            _db.execute(
              'UPDATE game SET white_id=?, black_id=?, data=? WHERE id=?',
              [row.$1, row.$2, row.$3, id],
            );
          }
        }
      }
      for (final MapEntry(key: round, value: byes) in after.byes.entries) {
        final had = before.byes[round];
        for (final MapEntry(key: player, value: data) in byes.entries) {
          final old = had?[player];
          if (old == null) {
            _db.execute('INSERT INTO bye VALUES(?,?,?,?)', [
              round.$1,
              round.$2,
              player,
              data,
            ]);
          } else if (old != data) {
            _db.execute(
              'UPDATE bye SET data=? WHERE section_id=? AND round_number=? AND player_id=?',
              [data, round.$1, round.$2, player],
            );
          }
        }
      }
    }
    assert(() {
      if (!debugVerifyWrites) return true;
      final read = _Rows(_read(_db)!);
      return read.meta == after.meta && read.sameTournamentRows(after);
    }(), 'The event read back differs from the event saved.');
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  /// The node the stored event is at: the one named by the latest audit row.
  int? _head() => _headOf(_db);
  static int? _headOf(CommonDatabase db) =>
      db
              .select(
                'SELECT node FROM audit WHERE node IS NOT NULL ORDER BY id DESC LIMIT 1',
              )
              .firstOrNull?['node']
          as int?;

  /// Full snapshots, compressed, so any node opens without replaying others.
  /// One costs about 80 bytes per player and 35 per game: 300 players through
  /// five rounds, every result entered singly, come to about 18 MB.
  static int _addNode(
    CommonDatabase db,
    int? parent,
    String action,
    Event state,
  ) {
    db.execute(
      'INSERT INTO node(parent,action,timestamp,state) VALUES(?,?,?,?)',
      [parent, action, _now(), zlibEncode(utf8.encode(state.encode()))],
    );
    return db.lastInsertRowId;
  }

  @override
  Event snapshot(int node) {
    final row = _db.select('SELECT state FROM node WHERE id=?', [
      node,
    ]).firstOrNull;
    if (row == null) {
      throw const TournamentException('That point in history is missing.');
    }
    return _decodeState(row['state'] as List<int>);
  }

  /// SQLITE_IOERR or SQLITE_CANTOPEN while the event is open: the file's
  /// drive or folder has gone.
  static bool _deviceGone(SqliteException error) =>
      error.resultCode == 10 || error.resultCode == 14;

  /// Runs [write] as one transaction that saves a new revision, then empties
  /// the recovery file. Nothing is remembered as stored unless it committed.
  Event _save(Event Function(_Rows? before) write) {
    if (_writtenOver()) throw const EventFileOverwritten();
    try {
      _db.execute('BEGIN IMMEDIATE');
      final Event saved;
      try {
        saved = write(_current());
        _mark();
        _db.execute('COMMIT');
      } catch (_) {
        _stored = null;
        try {
          _rollback();
        } on SqliteException {
          // The failure being reported is the one worth knowing.
        }
        rethrow;
      }
      _known = saved;
      _unreachable = false;
      _checkpoint();
      _rememberFile();
      return saved;
    } on SqliteException catch (error) {
      if (!_deviceGone(error)) rethrow;
      _unreachable = true;
      throw const EventFileUnreachable();
    }
  }

  @override
  Event commit(
    Event next, {
    required int expectedRevision,
    required String action,
  }) {
    validateEvent(next);
    return _save((before) {
      if ((before?.revision ?? 0) != expectedRevision) {
        throw const TournamentException(
          'This event changed. Reload before applying this action.',
        );
      }
      if (before != null && before.id != next.id) {
        throw const TournamentException(
          'Cannot replace this file with a different event.',
        );
      }
      final committed = next.copy(
        revision: expectedRevision + 1,
        practice: (before?.practice ?? false) || next.practice,
      );
      final rows = _Rows(committed);
      _store(before, rows);
      final head = _head();
      final int node;
      if (head != null && before != null && before.differsOnlyInBackups(rows)) {
        // Where backups go is this computer's setting: logged, but not a
        // point in the tournament's history.
        node = head;
      } else {
        // Redoing a step by hand returns to its node instead of branching a twin.
        final children = head == null
            ? const <int>[]
            : [
                for (final r in _db.select(
                  'SELECT id FROM node WHERE parent=? ORDER BY id',
                  [head],
                ))
                  r['id'] as int,
              ];
        final content = children.isEmpty ? '' : tournamentContent(committed);
        node =
            children
                .where((id) => tournamentContent(snapshot(id)) == content)
                .firstOrNull ??
            _addNode(_db, head, action, committed);
        _differsFromHistory = false;
      }
      _db.execute(
        'INSERT INTO audit(revision,action,timestamp,node) VALUES(?,?,?,?)',
        [committed.revision, action, _now(), node],
      );
      _stored = rows;
      return committed;
    });
  }

  @override
  Event checkout(
    int node, {
    required int expectedRevision,
    required String action,
  }) => _save((current) {
    if (current == null || current.revision != expectedRevision) {
      throw const TournamentException(
        'This event changed. Reload before applying this action.',
      );
    }
    final target = snapshot(node);
    if (target.id != current.id) {
      throw const TournamentException(
        'That point in history belongs to a different event.',
      );
    }
    final restored = target.copy(
      revision: current.revision + 1,
      practice: current.practice || target.practice,
      // History never changes where this computer keeps its backups.
      backupFolder: current.backupFolder,
      lastBackupRevision: current.lastBackupRevision,
    );
    validateEvent(restored);
    final rows = _Rows(restored);
    _store(current, rows);
    _db.execute(
      'INSERT INTO audit(revision,action,timestamp,node) VALUES(?,?,?,?)',
      [restored.revision, action, _now(), node],
    );
    _stored = rows;
    _differsFromHistory = false;
    return restored;
  });

  @override
  HistoryGraph historyGraph() => HistoryGraph([
    for (final r in _db.select(
      'SELECT id,parent,action,timestamp,(SELECT MAX(a.id) FROM audit a WHERE a.node=node.id) AS visit FROM node',
    ))
      HistoryNode(
        id: r['id'] as int,
        parent: r['parent'] as int?,
        action: r['action'] as String,
        timestamp: r['timestamp'] as String,
        lastVisit: (r['visit'] ?? 0) as int,
      ),
  ], _head());

  /// The permanent log: every command and every move through history.
  @override
  List<Json> history() => [
    for (final r in _db.select(
      'SELECT revision,action,timestamp,node FROM audit ORDER BY id DESC',
    ))
      Map<String, dynamic>.from(r),
  ];
  @override
  String? lastSaved() =>
      _db
              .select('SELECT timestamp FROM audit ORDER BY id DESC LIMIT 1')
              .firstOrNull?['timestamp']
          as String?;
  @override
  String? readPreference(String key) => _preference(_db, key);
  @override
  void writePreference(String key, String value) => _setting(
    'INSERT INTO preference VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );

  @override
  void deletePreference(String key) =>
      _setting('DELETE FROM preference WHERE key=?', [key]);

  /// A preference is a save like any other: it leaves the recovery file
  /// empty, and a drive that has gone is reported in plain words.
  void _setting(String sql, List<Object?> parameters) {
    if (_writtenOver()) throw const EventFileOverwritten();
    try {
      _db.execute('BEGIN IMMEDIATE');
      try {
        _db.execute(sql, parameters);
        _mark();
        _db.execute('COMMIT');
      } catch (_) {
        try {
          _rollback();
        } on SqliteException {
          // The failure being reported is the one worth knowing.
        }
        rethrow;
      }
    } on SqliteException catch (error) {
      if (!_deviceGone(error)) rethrow;
      _unreachable = true;
      throw const EventFileUnreachable();
    }
    _checkpoint();
    _rememberFile();
  }

  static const _withoutHistory =
      'The event file can no longer be read in full. The copy holds the event '
      'as last saved, but not its earlier history, so nothing before now can '
      'be undone in it. Carry on in the copy.';

  /// A copy of the event at [path], a new name, read back and compared with
  /// the event as last saved before it counts. When the event's own file
  /// cannot be read any more (its drive has gone, it is damaged, or another
  /// program wrote over it) the copy holds the event without its earlier
  /// history, which is worth far more than no copy; the message returned
  /// says so.
  String? _copyTo(String path) {
    final event = _known;
    Object? cause;
    try {
      _db.execute('VACUUM INTO ?', [path]);
      if (_faithful(path, _expect(event))) return null;
      cause = 'the copy differs from the event';
    } on SqliteException catch (error) {
      if (event == null || (!_overwritten && _readable())) {
        if (error.resultCode != 14) rethrow; // SQLITE_CANTOPEN
        throw TournamentException(
          'The copy could not be written in ${p.dirname(path)}. Check that '
          'you can save files there, or choose another folder.',
        );
      }
      cause = error;
    }
    deleteEventFile(path);
    if (event == null) {
      throw const TournamentException('Backup verification failed.');
    }
    _writeWithoutHistory(path, event);
    if (!_faithful(path, _expect(event, history: false))) {
      throw const TournamentException('Backup verification failed.');
    }
    Diagnostics.record(
      'copy event',
      'saved without history',
      error: cause,
      context: {'path': _path, 'revision': event.revision},
    );
    return _withoutHistory;
  }

  /// What a copy must hold to count: [event], every point of its history
  /// unless there is none to copy, and, when the file was written over and
  /// its pages may be the other program's, each of those readable.
  _Expected? _expect(Event? event, {bool history = true}) {
    if (event == null) return null;
    return (
      event: event,
      states: history ? _states(_db) : null,
      every: _overwritten,
    );
  }

  static String _states(CommonDatabase db) =>
      '${db.select('SELECT COUNT(*),MAX(id) FROM node').first.values} ${_headOf(db)}';

  /// Whether the copy at [path] is sound and holds what is [expected].
  static bool _faithful(String path, _Expected? expected) {
    try {
      final copy = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        if (!_sound(copy)) return false;
        if (expected == null) return true;
        final rows = _Rows(expected.event), read = _Rows(_read(copy)!);
        if (read.meta != rows.meta || !read.sameTournamentRows(rows)) {
          return false;
        }
        if (expected.states != null && _states(copy) != expected.states) {
          return false;
        }
        return !expected.every ||
            copy
                .select('SELECT id FROM node')
                .every((row) => _stateAt(copy, row['id'] as int) != null);
      } finally {
        copy.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// As [backup] to a new name, keeping the app waiting only while the event
  /// is copied to this computer's temporary folder. Reading the copy back
  /// and writing it to [destination], perhaps a slow USB stick, are done
  /// beside it.
  @override
  Future<String?> backupInBackground(String destination) async {
    validateBackupDestination(destination);
    createDirectoryDurably(p.dirname(destination));
    final scratch = scratchEventPath();
    try {
      _db.execute('VACUUM INTO ?', [scratch]);
      if (await _publishAside(scratch, destination, _expect(_known))) {
        return null;
      }
    } catch (error) {
      Diagnostics.record(
        'copy event',
        'not copied in the background',
        error: error,
        context: {'path': destination},
      );
    } finally {
      try {
        deleteEventFile(scratch);
      } on FileSystemException {
        // A leftover in the temporary folder is harmless.
      }
    }
    if (_closed) throw const TournamentException('This event has closed.');
    // A drive pulled meanwhile must not leave its folder made on this disk.
    if (!Directory(p.dirname(destination)).existsSync()) {
      throw const TournamentException('The backup folder is not there.');
    }
    // The careful way, which also says what is wrong.
    return backup(destination);
  }

  // Static, so nothing of the open event is sent along with the work.
  static Future<bool> _publishAside(
    String scratch,
    String destination,
    _Expected? expected,
  ) => Isolate.run(() {
    final staging = File(
      '$destination.$pid-${DateTime.now().microsecondsSinceEpoch}.partial',
    );
    try {
      File(scratch).copySync(staging.path);
      final handle = staging.openSync(mode: FileMode.append);
      try {
        handle.flushSync();
      } finally {
        handle.closeSync();
      }
      if (!_faithful(staging.path, expected)) return false;
      publishFile(staging.path, destination);
      return true;
    } finally {
      if (staging.existsSync()) staging.deleteSync();
    }
  });

  /// Publishes a verified, independently openable snapshot at [destination].
  /// The copy is built and checked under a temporary sibling name, so a crash
  /// never leaves a partial file under the requested name.
  @override
  String? backup(String destination, {bool replaceExisting = false}) {
    const exists = TournamentException(
      'Choose a new backup filename; existing copies are never overwritten.',
    );
    validateBackupDestination(destination);
    if (!replaceExisting && File(destination).existsSync()) throw exists;
    final replacing = replaceExisting && File(destination).existsSync();
    createDirectoryDurably(p.dirname(destination));
    final staging = File(
      '$destination.$pid-${DateTime.now().microsecondsSinceEpoch}.partial',
    );
    try {
      final lost = _copyTo(staging.path);
      // VACUUM INTO is consistent but not necessarily durable; sync first.
      final handle = staging.openSync(mode: FileMode.append);
      try {
        handle.flushSync();
      } finally {
        handle.closeSync();
      }
      try {
        void publish() =>
            publishFile(staging.path, destination, replaceExisting: replacing);
        if (replacing) {
          _replace(destination, publish);
        } else {
          publish();
        }
      } on FileSystemException {
        if (!replacing &&
            staging.existsSync() &&
            FileSystemEntity.typeSync(destination, followLinks: false) !=
                FileSystemEntityType.notFound) {
          throw exists;
        }
        rethrow;
      }
      return lost;
    } finally {
      if (staging.existsSync()) staging.deleteSync();
    }
  }

  /// Whether the whole event file can still be read.
  bool _readable() {
    try {
      return _db.select('PRAGMA quick_check(1)').first.values.first == 'ok';
    } on SqliteException {
      return false;
    }
  }

  /// A new event file at [path] holding [event] as it stands, its history
  /// starting there.
  static void _writeWithoutHistory(String path, Event event) {
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA synchronous = FULL');
      db.execute('BEGIN EXCLUSIVE');
      db.execute(_schema);
      db.execute('CREATE INDEX IF NOT EXISTS audit_node ON audit(node)');
      _writeAll(db, _Rows(event));
      db.execute(
        'INSERT INTO audit(revision,action,timestamp,node) VALUES(?,?,?,?)',
        [
          event.revision,
          'Copy saved without earlier history',
          _now(),
          _addNode(db, null, 'Earlier changes', event),
        ],
      );
      db.execute('PRAGMA user_version = $schemaVersion');
      db.execute('COMMIT');
    } finally {
      db.close();
    }
  }

  @override
  List<int> snapshotBytes() {
    final staging = scratchEventPath();
    try {
      _copyTo(staging);
      return readEventFile(staging)!;
    } finally {
      deleteEventFile(staging);
    }
  }

  /// Reject active databases and recovery files before staging and publication.
  static void validateBackupDestination(String destination) {
    // A name that is not a full path here, such as a folder chosen on another
    // kind of computer, would land wherever the app happened to be started.
    if (!isFullPathHere(destination)) {
      throw const TournamentException('Choose a full path for the copy.');
    }
    final name = p.basename(destination).toLowerCase();
    if (ownsPath(destination) ||
        ['-wal', '-shm', '-journal'].any(name.endsWith)) {
      throw const TournamentException(
        'This is an open event file or a database recovery file. Choose another location for the copy.',
      );
    }
  }

  /// Native selected-file publication can await Foundation while retaining the
  /// same SQLite replacement lock used by portable, synchronous backups.
  static Future<void> replaceBackup(
    String destination,
    Future<void> Function(bool replaceExisting) publish, {
    bool? replaceExisting,
  }) async {
    validateBackupDestination(destination);
    final replacing =
        (replaceExisting ?? true) && File(destination).existsSync();
    final lock = replacing ? _lockReplacement(destination) : null;
    try {
      // An absent target has no SQLite lock. Native publication must remain
      // exclusive if another file appears while awaiting coordination.
      await publish(replacing);
    } finally {
      lock?.close();
    }
  }

  static void _replace(String destination, void Function() publish) {
    validateBackupDestination(destination);
    final lock = _lockReplacement(destination);
    try {
      publish();
    } finally {
      lock?.close();
    }
  }

  /// Keep SQLite ownership until POSIX publication; a preflight check alone
  /// leaves a window in which another process can acquire the old database.
  /// Closing the handle rolls back its read-only exclusive transaction.
  static CommonDatabase? _lockReplacement(String destination) {
    final resolved = File(destination).existsSync()
        ? File(destination).resolveSymbolicLinksSync()
        : destination;
    bool present(String suffix) =>
        FileSystemEntity.typeSync('$resolved$suffix', followLinks: false) !=
        FileSystemEntityType.notFound;
    const unavailable = TournamentException(
      'This event may be open or awaiting recovery. Open and close it before replacing it.',
    );
    final wal = File('$resolved-wal');
    if (present('-journal') ||
        (present('-wal') && (!wal.existsSync() || wal.lengthSync() != 0))) {
      throw unavailable;
    }
    if (!File(resolved).existsSync()) {
      if (present('-wal') || present('-shm')) throw unavailable;
      return null;
    }
    CommonDatabase? check;
    try {
      try {
        check = sqlite3.open(resolved, mode: OpenMode.readWrite);
        check.execute('PRAGMA busy_timeout = 1000');
        // Check even when no sidecars exist: DELETE-mode readers and reserved
        // writers need not have created a journal. No raw File handle is
        // closed here because POSIX close could release SQLite's locks.
        check.select('SELECT name FROM sqlite_master LIMIT 1');
        if (check.select('PRAGMA journal_mode = DELETE').first.values.first !=
            'delete') {
          throw unavailable;
        }
        check.execute('BEGIN EXCLUSIVE');
      } on SqliteException catch (error) {
        if (error.resultCode != 26 || present('-wal') || present('-shm')) {
          throw unavailable;
        }
        // A user-confirmed ordinary file may be replaced as before.
        check?.close();
        check = null;
      }
      if (Platform.isWindows) {
        // SQLite handles disallow delete sharing on Windows. Closing ours is
        // required for MoveFileEx; any competing open handle blocks the move.
        check?.close();
        check = null;
      }
      return check;
    } catch (_) {
      check?.close();
      rethrow;
    }
  }

  /// Folds the WAL into the event file first, so the .meow alone holds every
  /// commit once the event is closed.
  @override
  void close() {
    if (_closed) return;
    // The last chance to keep the work of an event written over meanwhile.
    final over = _writtenOver();
    _closed = true;
    if (over) {
      _keepRecoveryFile(_db, true);
    } else {
      _checkpoint();
    }
    _db.close();
    _held?.close();
    _owners.remove(this);
  }
}

/// An event as the rows it is stored in: one per player, section, membership,
/// round, game and bye, each with its JSON text, in stored order. Comparing
/// two of these tells a save which rows to write.
class _Rows {
  _Rows(Event event)
    : id = event.id,
      revision = event.revision,
      practice = event.practice,
      backupFolder = event.backupFolder,
      lastBackupRevision = event.lastBackupRevision {
    final json = event.toJson()
      ..remove('players')
      ..remove('sections');
    meta = jsonEncode(json);
    tournamentMeta = jsonEncode(
      json..removeWhere((key, _) => computerEventFields.contains(key)),
    );
    for (final player in event.players) {
      players[player.id] = jsonEncode(player.toJson());
    }
    for (final (index, s) in event.sections.indexed) {
      sections[s.id] = (
        index,
        jsonEncode(
          s.toJson()
            ..remove('players')
            ..remove('rounds'),
        ),
      );
      for (final (i, player) in s.players.indexed) {
        membership[(s.id, player)] = i;
      }
      for (final r in s.rounds) {
        final round = (s.id, r.number);
        rounds[round] = jsonEncode(
          r.toJson()
            ..remove('games')
            ..remove('byes'),
        );
        games[round] = {
          for (final g in r.games)
            g.id: (g.white, g.black, jsonEncode(g.toJson())),
        };
        byes[round] = {
          for (final b in r.byes) b.player: jsonEncode(b.toJson()),
        };
      }
    }
  }

  final String id;
  final int revision;
  final bool practice;
  final String backupFolder;
  final int? lastBackupRevision;

  /// The event row: everything but players and sections.
  late final String meta;

  /// [meta] without the revision and where backups go.
  late final String tournamentMeta;
  final players = <String, String>{};
  final sections = <String, (int, String)>{};
  final membership = <(String, String), int>{};
  final rounds = <(String, int), String>{};
  final games = <(String, int), Map<String, (String, String, String)>>{};
  final byes = <(String, int), Map<String, String>>{};

  static bool _same<K, V>(Map<K, V> a, Map<K, V> b) {
    if (a.length != b.length) return false;
    final other = b.entries.iterator;
    for (final entry in a.entries) {
      other.moveNext();
      if (entry.key != other.current.key ||
          entry.value != other.current.value) {
        return false;
      }
    }
    return true;
  }

  static bool _sameGroups<K, V>(
    Map<(String, int), Map<K, V>> a,
    Map<(String, int), Map<K, V>> b,
  ) =>
      a.length == b.length &&
      a.entries.every((entry) {
        final other = b[entry.key];
        return other != null && _same(entry.value, other);
      });

  /// Whether every row but the event's own is the same, in the same order.
  bool sameTournamentRows(_Rows other) =>
      _same(players, other.players) &&
      _same(sections, other.sections) &&
      _same(membership, other.membership) &&
      _same(rounds, other.rounds) &&
      _sameGroups(games, other.games) &&
      _sameGroups(byes, other.byes);

  /// Whether [other] is this event with only its backup settings changed.
  bool differsOnlyInBackups(_Rows other) =>
      (backupFolder != other.backupFolder ||
          lastBackupRevision != other.lastBackupRevision) &&
      tournamentMeta == other.tournamentMeta &&
      sameTournamentRows(other);

  /// Whether the rows kept from [before] come in the same order in [after]
  /// and every new one comes after them: the order they are read back in
  /// when the new ones are simply inserted.
  static bool _appends<K>(Map<K, Object?> before, Map<K, Object?> after) {
    final kept = before.keys.where(after.containsKey).iterator;
    var added = false;
    for (final key in after.keys) {
      if (!before.containsKey(key)) {
        added = true;
      } else if (added || !kept.moveNext() || kept.current != key) {
        return false;
      }
    }
    return true;
  }

  /// Whether saving [after] over this needs no row moved: players, and the
  /// games and byes of each round, are stored in insertion order.
  bool keepsOrderIn(_Rows after) =>
      id == after.id &&
      _appends(players, after.players) &&
      after.games.entries.every(
        (round) => _appends(games[round.key] ?? const {}, round.value),
      ) &&
      after.byes.entries.every(
        (round) => _appends(byes[round.key] ?? const {}, round.value),
      );
}
