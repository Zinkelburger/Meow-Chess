import '../domain/history.dart';
import '../domain/model.dart';

/// What has become of an open event's file.
enum EventFileProblem {
  /// Moved, renamed, trashed, deleted or replaced while open. The open event
  /// still takes changes, but they are no longer in a file at that name.
  moved,

  /// The drive or folder holding it cannot be reached, so nothing saves.
  unreachable,

  /// Written over by another program while open. Nothing more is saved into
  /// it; the event as last saved here is kept in a copy
  /// ([EventRepository.keptCopy]).
  overwritten,

  /// The browser refused to store the last changes, usually for want of
  /// space. They are in this tab only, and are tried again by themselves.
  notStored,
}

/// A change that could not be saved because the event file's drive or folder
/// has gone: a pulled USB stick, a dropped network share.
class EventFileUnreachable extends TournamentException {
  const EventFileUnreachable()
    : super(
        'The drive or folder holding this event can no longer be reached, so '
        'this change was not saved. Reconnect it and reopen the event, or save '
        'a copy somewhere else and carry on in the copy.',
      );
}

/// A change that was not saved because another program has written over the
/// event file: saving into what is there now would mix two events.
class EventFileOverwritten extends TournamentException {
  const EventFileOverwritten()
    : super(
        'Another program has written over this event file while it was open, '
        'so this change was not saved. Carry on in the copy that was kept, '
        'or save a copy, and enter the change again there.',
      );
}

/// An event file that is damaged. It is refused before anything in it is
/// changed.
class EventFileDamaged extends TournamentException {
  EventFileDamaged({this.revision, this.backup})
    : super(
        'This event file is damaged, so it was not opened and nothing in it '
        'was changed. ${[backup == null ? 'Open your newest backup copy' : 'Open your newest backup copy ($backup)', if (revision != null) 'or recover the event from the history in the file, as it was at revision $revision, and check its latest results'].join(', ')}.',
      );

  /// The newest revision the file's history still holds, if any. It can be
  /// older than the last one saved when the history is damaged too.
  final int? revision;
  bool get recoverable => revision != null;

  /// The last backup made of the event, where it is still there.
  final String? backup;
}

abstract interface class EventRepository {
  Event? load();

  /// Saves [next] as the next revision. A change to nothing but where backups
  /// go is saved and logged without adding a point to the history, because
  /// that is a setting of this computer, not part of the tournament.
  Event commit(
    Event next, {
    required int expectedRevision,
    required String action,
  });

  /// Moves the event to the saved state of history [node]. The revision still
  /// advances, so proposals made against the previous state stay stale. The
  /// backup folder stays as it is now: history never changes it.
  Event checkout(
    int node, {
    required int expectedRevision,
    required String action,
  });
  HistoryGraph historyGraph();
  Event snapshot(int node);
  List<Json> history();

  /// When the event was last saved: the newest audit row, which a history
  /// move writes too. Null before the first save.
  String? lastSaved();
  String? readPreference(String key);
  void writePreference(String key, String value);

  /// Forgets a preference, so reading it gives null again.
  void deletePreference(String key);

  /// Whether the event's file is still where it was opened, checked now.
  /// Null while it is.
  EventFileProblem? checkFile();

  /// Where the event as last saved was put when its own file was written
  /// over ([EventFileProblem.overwritten]); null when it could not be.
  String? get keptCopy;

  /// Which drive [folder] is on, to notice when it no longer is on that one:
  /// a USB stick pulled out can leave an empty folder of the same name on
  /// the computer. Null when it is not there or the system does not say.
  String? driveOf(String folder);

  /// Something the director should know about how the file was found when it
  /// was opened; null when there is nothing to say.
  String? get openNotice;

  /// Whether the event as opened is not what its history last saved, so that
  /// going back to that point changes something.
  bool get differsFromHistory;

  /// Whether the last save is where it is kept. A file on disk always is
  /// once saving returns; a browser stores it a moment later, or refuses
  /// ([EventFileProblem.notStored]), so until then it is not called saved.
  bool get stored;

  /// [replaceExisting] is reserved for user-confirmed native Save dialogs.
  /// The copy is read back and compared with the event before it is given
  /// its name. When the event's own file can no longer be read in full, the
  /// copy holds the event as last saved without its earlier history, and
  /// the return value says so in a director's words; null is a full copy.
  String? backup(String destination, {bool replaceExisting = false});

  /// [backup] to a new name while the app goes on; it fails the same way.
  Future<String?> backupInBackground(String destination);

  /// A verified, independently openable copy of the event as bytes, for the
  /// browser version's downloads.
  List<int> snapshotBytes();
  void close();
}

/// Whether going from [before] to [after] changes only where backups go.
bool backupSettingsOnly(Event before, Event after) =>
    (before.backupFolder != after.backupFolder ||
        before.lastBackupRevision != after.lastBackupRevision) &&
    tournamentContent(before) == tournamentContent(after);
