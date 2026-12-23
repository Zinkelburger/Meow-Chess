import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io' show Directory, File, FileSystemException, Platform;
import 'dart:isolate';
import 'dart:math' show Random, max;

import 'full_path.dart';
import 'headless_foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../domain/bye_policy.dart';
import '../domain/eligibility.dart';
import '../domain/fide.dart';
import '../domain/fide_pairing.dart' show fideDutchPolicy;
import '../domain/history.dart';
import '../domain/holland.dart';
import '../domain/knockout.dart';
import '../domain/recovery.dart';
import '../domain/result_correction.dart';
import '../domain/rulings.dart';
import '../domain/section_placement.dart';
import '../domain/model.dart';
import '../domain/member_observation.dart';
import '../domain/rating_choice.dart';
import '../domain/rating_update.dart';
import '../domain/ladder.dart';
import '../domain/pairing.dart';
import '../domain/round_facts.dart' show numbersByRating, ratingNumbering;
import '../domain/trf.dart' show bakuGroupLast;
import '../domain/us_chess.dart';
import 'event_repository.dart';
import 'diagnostics.dart';
import 'failures.dart';
import 'workspace_state_core.dart';

part 'controller_bughouse.dart';
part 'controller_history.dart';
part 'controller_knockout.dart';
part 'controller_ladder.dart';
part 'controller_quads.dart';
part 'controller_ratings.dart';
part 'controller_results.dart';
part 'controller_roster.dart';
part 'controller_rounds.dart';
part 'controller_sections.dart';

/// True in the browser version, which has no folders to back up to.
const _browser = bool.fromEnvironment('dart.library.js_interop');

/// For tests: stands in for this computer, as if the file had been carried
/// to another one.
String? debugComputer;

/// Tells this computer and user account from any other without naming
/// either in the event file. Backup settings apply only where they were
/// chosen: a folder on one computer means nothing on the next.
String thisComputer() {
  if (debugComputer case final name?) return name;
  if (_browser) return 'browser';
  final environment = Platform.environment;
  final name =
      '${Platform.localHostname}\u0000'
      '${environment['USERNAME'] ?? environment['USER'] ?? ''}';
  // FNV-1a over the UTF-8 bytes.
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(name)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// The start of a backup copy's file name: the event's name in the letters,
/// digits and hyphens every file system accepts, so copies of different
/// events can be told apart in one folder.
String backupFileStem(String eventName) {
  var stem = nameKey(
    eventName,
  ).replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (stem.length > 40) {
    stem = stem.substring(0, 40).replaceAll(RegExp(r'-+$'), '');
  }
  return stem.isEmpty ? 'event' : stem;
}

class PairingBatch {
  const PairingBatch(this.revision, this.rounds, this.issues);
  final int revision;
  final Map<String, Round> rounds;
  final Map<String, String> issues;
}

/// What every command group needs from the controller: the current event,
/// the one way to commit a change, and lookups that refuse plainly.
mixin _CommandContext {
  EventRepository get repository;
  Event? get event;

  /// Commits [next] as one audited revision.
  void change(String action, Event next);
  String newId();

  /// Copies the saved event to the backup folder, warning on failure.
  void secondaryBackup();

  // From the round commands, for a change that also pairs.
  Future<T> whilePairing<T>(Future<T> Function() work);
  Future<PairingBatch> runProposal(
    Event snapshot,
    String? sectionId,
    bool onlyReady,
  );
  Event _posted(Event e, Map<String, Round> rounds);

  Section _section(String id) =>
      event!.sections.where((s) => s.id == id).firstOrNull ??
      (throw const TournamentException('That section no longer exists.'));
}

/// The tournament commands shared by the desktop app and the headless tools.
/// Each command validates against the current event and commits at most one
/// audited revision through [change]; the command groups live in part files.
class TournamentControllerCore extends ChangeNotifier
    with
        _CommandContext,
        _ControllerHistory,
        _RosterCommands,
        _RatingCommands,
        _SectionCommands,
        _BughouseCommands,
        _KnockoutCommands,
        _QuadCommands,
        _RoundCommands,
        _ResultCommands {
  TournamentControllerCore(this.repository) {
    try {
      event = repository.load();
    } catch (_) {
      // Construction did not return an owner who could release the connection.
      // A close failure must not hide the original invalid-event error.
      try {
        repository.close();
      } catch (closeError, stack) {
        Diagnostics.record(
          'close event after failed load',
          'failed',
          error: closeError,
          stack: stack,
        );
      }
      rethrow;
    }
    try {
      _useThisComputersBackups();
      // A copy that failed, or was never made, before the event was closed
      // is still owed.
      final copied = repository.readPreference('lastBackup')?.split('|').first;
      _uncopied = (int.tryParse(copied ?? '') ?? 0) < (event?.revision ?? 0);
    } catch (error, stack) {
      // The event is open; a foreign folder is still refused when a backup
      // is attempted.
      Diagnostics.record(
        'backup settings',
        'failed',
        error: error,
        stack: stack,
      );
    }
  }
  @override
  final EventRepository repository;
  late final _workspaceState = WorkspaceStateCore(repository);
  WorkspaceStateCore get workspaceState => _workspaceState;
  @override
  Event? event;
  String? backupWarning;

  /// What has become of the event's file since it was opened, as of the last
  /// [checkFile]; null while it is where it was.
  @override
  EventFileProblem? fileProblem;

  /// [fileProblem] in a director's words, with what to do about it. The
  /// status bar may show only its start, so what matters most leads.
  String? get fileWarning => switch (fileProblem) {
    null => null,
    EventFileProblem.moved =>
      'Event file moved or deleted. What you enter now is kept only until this '
          'window closes. Save a copy under a new name and carry on in the '
          'copy.',
    EventFileProblem.unreachable =>
      'Changes are not being saved: the drive or folder holding this event '
          'can no longer be reached. Reconnect it and reopen the event, or '
          'save a copy somewhere else and carry on in the copy.',
    EventFileProblem.overwritten =>
      'Changes are not being saved: another program has written over this '
          'event file while it was open. '
          '${repository.keptCopy == null ? 'Save a copy under a new name and carry on in the copy.' : 'The event as last saved was kept in ${repository.keptCopy}. Open that copy and carry on there.'}',
    EventFileProblem.notStored =>
      'The latest changes are only in this tab: this browser has not stored '
          'them, usually because it is out of space. Download a copy now and '
          'keep the tab open. They are tried again every few seconds, so '
          'they will be stored once there is room. Deleting events you no '
          'longer need from the start screen makes room.',
  };

  /// How the file was found when it was opened, when there is something to
  /// know; null once the director has read it.
  String? get openNotice => _noticeRead ? null : repository.openNotice;
  bool _noticeRead = false;
  @override
  void dismissOpenNotice() {
    _noticeRead = true;
    notifyListeners();
  }

  /// Whether the file was found to hold something else than its history last
  /// saved, and nothing has been changed since.
  bool get canReturnToLastSave => repository.differsFromHistory;

  /// Looks whether the event file is still where it was opened, and tells
  /// listeners when that has changed. Cheap enough to call before every save
  /// and every few seconds.
  @override
  void checkFile() {
    if (_closed) return;
    final found = repository.checkFile();
    if (found == fileProblem) return;
    fileProblem = found;
    Diagnostics.record(
      'event file',
      found == null ? 'back where it was opened' : found.name,
      context: {'eventId': event?.id, 'revision': event?.revision},
    );
    notifyListeners();
  }

  /// The event encoded, kept so comparing a change with it does not encode
  /// the whole event again each time.
  String _encoded(Event current) {
    if (!identical(_encodedEvent, current)) {
      _encodedEvent = current;
      _encoding = current.encode();
    }
    return _encoding;
  }

  Event? _encodedEvent;
  String _encoding = '';

  /// Backup settings are this computer's. When the file was last used on
  /// another one, its folder and last-copy record are set aside under that
  /// computer's name and this computer's own are brought back, so a folder
  /// from elsewhere is never written to here and the last backup shown is
  /// one made here.
  void _useThisComputersBackups() {
    final e = event;
    if (e == null || _browser) return;
    final here = thisComputer();
    final owner = repository.readPreference('backupComputer');
    final last = repository.readPreference('lastBackup');
    final usable = e.backupFolder.isEmpty || isFullPathHere(e.backupFolder);
    if (owner == here && usable) return;
    if (owner == null && usable) {
      // Saved before backups were tied to a computer: take the folder as
      // ours, but not the record of a copy that is not here.
      if (last != null &&
          !File(last.split('|').elementAtOrNull(1) ?? '').existsSync()) {
        repository.deletePreference('lastBackup');
      }
      if (e.backupFolder.isNotEmpty) {
        repository.writePreference('backupComputer', here);
      }
      return;
    }
    final theirs = e.backupFolder;
    final other = owner == null || owner == here ? 'other' : owner;
    if (theirs.isNotEmpty) {
      repository.writePreference('backupFolder@$other', theirs);
    }
    if (last != null) repository.writePreference('lastBackup@$other', last);
    var mine = repository.readPreference('backupFolder@$here') ?? '';
    if (!isFullPathHere(mine)) mine = '';
    final mineLast = repository.readPreference('lastBackup@$here');
    if (mineLast == null) {
      repository.deletePreference('lastBackup');
    } else {
      repository.writePreference('lastBackup', mineLast);
    }
    repository.writePreference('backupComputer', here);
    if (mine != theirs) {
      event = repository.commit(
        e.copy(backupFolder: mine),
        expectedRevision: e.revision,
        action: 'Use this computer\'s backup folder',
      );
    }
    if (mine.isEmpty && theirs.isNotEmpty) {
      backupWarning =
          'Backups are off on this computer. This event\'s backup folder '
          '($theirs) was chosen on another computer; choose a folder here in '
          'Backups.';
    }
  }

  @override
  bool _closed = false;

  /// Whether the event file has closed; work that outlives a screen checks
  /// this before it commits.
  bool get closed => _closed;
  @override
  String newId() => const Uuid().v4();
  void create(String name, {bool practice = false}) => change(
    'Create event',
    Event(
      id: newId(),
      name: name,
      date: DateTime.now().toIso8601String().substring(0, 10),
      practice: practice,
    ),
  );

  /// Commits [next] as one audited revision. A command that changes nothing
  /// (a retried click, an unchanged dialog) is acknowledged without a revision.
  @override
  void change(String action, Event next) {
    final context = <String, Object?>{
      'action': action,
      'eventId': next.id,
      'revision': event?.revision,
      'players': next.players.length,
    };
    Diagnostics.record('save event', 'started', context: context);
    try {
      if (_closed) throw const TournamentException('This event has closed.');
      if (event != null && next.encode() == _encoded(event!)) {
        Diagnostics.record('save event', 'unchanged', context: context);
        return;
      }
      _refuseNewDuplicateSectionName(event, next);
      _refuseDoubleBooking(next);
      final previous = event;
      // Where backups go is this computer's setting, saved without a point
      // in the history, so there is no step to describe or to undo.
      final setting = previous != null && backupSettingsOnly(previous, next);
      checkFile();
      event = repository.commit(
        next,
        expectedRevision: event?.revision ?? 0,
        action: action,
      );
      _graph = null;
      if (!setting) {
        lastMove = null;
        _uncopied = true;
        if (previous != null) _rememberMarks(previous, event!);
      }
      if (!_browser && previous?.backupFolder != event!.backupFolder) {
        repository.writePreference('backupComputer', thisComputer());
      }
      Diagnostics.record(
        'save event',
        'succeeded',
        context: {...context, 'revision': event!.revision},
      );
    } catch (error, stack) {
      Diagnostics.record(
        'save event',
        'failed',
        context: context,
        error: error,
        stack: stack,
      );
      // A drive that has gone is shown where the director will see it, not
      // only in the message for this one change.
      if (error is EventFileUnreachable) {
        fileProblem = EventFileProblem.unreachable;
        notifyListeners();
      }
      rethrow;
    }
    // Outside the try: the save has succeeded, so a failing listener must not
    // be logged as a failed save.
    notifyListeners();
  }

  /// Who is at a board now: each person with a game still waiting for a
  /// result, and where. A person's entries in different sections (side
  /// games, re-entries, Holland finals) are one person here.
  static Map<String, List<(Section, Game)>> _seated(Event e) {
    final out = <String, List<(Section, Game)>>{};
    final personOf = {for (final p in e.players) p.id: p.personId ?? p.id};
    for (final s in e.sections) {
      for (final r in s.unresolvedRounds) {
        for (final g in r.games.where((g) => !g.outcome.resolved)) {
          for (final id in [g.white, g.black]) {
            if (personOf[id] case final person?) {
              (out[person] ??= []).add((s, g));
            }
          }
        }
      }
    }
    return out;
  }

  /// Refuses any change that would seat one person at boards in two
  /// sections at once, whichever command it came from: pairing several
  /// sections together, a side game, a manual round or a repair. The
  /// repository's last check refuses such an event too (validateEvent);
  /// this refuses it first and says who and where.
  static void _refuseDoubleBooking(Event next) {
    for (final MapEntry(key: person, value: seats) in _seated(next).entries) {
      if ({for (final (s, _) in seats) s.id}.length < 2) continue;
      final (s1, g1) = seats.first;
      final (s2, g2) = seats.firstWhere((x) => x.$1.id != s1.id);
      final id = [
        g1.white,
        g1.black,
      ].firstWhere((id) => (next.player(id).personId ?? id) == person);
      throw TournamentException(
        '${next.player(id).name} would be at board ${g1.board} in ${s1.name} '
        'and board ${g2.board} in ${s2.name} at the same time. Enter the '
        'result in one before pairing the other.',
      );
    }
  }

  /// Refuses a change that gives two sections the same name. Older files
  /// that already hold duplicates still open and save.
  static void _refuseNewDuplicateSectionName(Event? previous, Event next) {
    Map<String, int> count(Iterable<Section> sections) {
      final out = <String, int>{};
      for (final s in sections) {
        final key = s.name.trim().toLowerCase();
        out[key] = (out[key] ?? 0) + 1;
      }
      return out;
    }

    final before = count(previous?.sections ?? const []);
    for (final MapEntry(:key, :value) in count(next.sections).entries) {
      if (value > 1 && value > (before[key] ?? 0)) {
        // Name the section that already had it, as the TD knows it.
        final name = [
          ...?previous?.sections,
          ...next.sections,
        ].firstWhere((s) => s.name.trim().toLowerCase() == key).name.trim();
        throw TournamentException(
          'There is already a section called $name. Choose another name.',
        );
      }
    }
  }

  /// A new name in the backup folder that says which event the copy is of:
  /// the event's name, the revision, the local date and time, and the start
  /// of the event's ID so two events of one name stay apart. A counter is
  /// added should that name be taken, as when a clock is set back.
  static String _backupDestination(Event e) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final id = e.id.replaceAll(RegExp('[^A-Za-z0-9]'), '');
    final base = [
      backupFileStem(e.name),
      'r${e.revision}',
      '${now.year}${two(now.month)}${two(now.day)}',
      '${two(now.hour)}${two(now.minute)}${two(now.second)}',
      if (id.isNotEmpty) id.substring(0, id.length < 8 ? id.length : 8),
    ].join('-');
    for (var copy = 1; ; copy++) {
      final destination = p.join(
        e.backupFolder,
        copy == 1 ? '$base.meow' : '$base-$copy.meow',
      );
      if (!File(destination).existsSync()) return destination;
    }
  }

  /// Where backups go when their folder cannot be used now, in a director's
  /// words; null when it can. A folder that has gone is never made again in
  /// its old place: that was a USB stick, and the copies would land on the
  /// laptop they are meant to outlive. One that has not been used yet is
  /// made when the folder above it is there.
  String? _backupFolderProblem(String folder) {
    // A folder from another kind of computer is not a full path here and
    // would otherwise be created wherever the app was started.
    if (!isFullPathHere(folder)) {
      return '$folder is not a folder on this computer. Choose a backup '
          'folder here in Backups.';
    }
    final last = repository.readPreference('lastBackup')?.split('|');
    final copy = last?.elementAtOrNull(1), drive = last?.elementAtOrNull(3);
    final used = copy != null && p.equals(p.dirname(copy), folder);
    if (!Directory(folder).existsSync()) {
      return !used && Directory(p.dirname(folder)).existsSync()
          ? null
          : '$folder is not there. If it is on a USB stick or another drive, '
                'connect it and retry; or choose another folder in Backups.';
    }
    final now = repository.driveOf(folder);
    if (used &&
        (drive ?? '').isNotEmpty &&
        now != null &&
        drive != now &&
        !File(copy).existsSync()) {
      return '$folder is now an empty folder on another drive: the one with '
          'your backups has gone. Connect it and retry, or choose the folder '
          'again in Backups.';
    }
    return null;
  }

  /// Whether the tournament has changed since the last copy made from here.
  bool _uncopied = false;
  final _sinceCopy = Stopwatch();

  /// Backs up to [folder] from now on, and once at once. Choosing the same
  /// folder again says it is the right one, whatever was there before.
  void useBackupFolder(String folder) {
    change('Set backup folder', event!.copy(backupFolder: folder));
    if (_backupFolderProblem(folder) != null) {
      repository.deletePreference('lastBackup');
    }
    secondaryBackup();
  }

  @override
  void secondaryBackup() {
    if (event!.backupFolder.isEmpty || _browser) {
      // Nothing to copy to; a notice that backups are off has been seen.
      if (backupWarning != null) {
        backupWarning = null;
        notifyListeners();
      }
      return;
    }
    _copyToFolder();
    notifyListeners();
  }

  /// Copies results entered since the last backup, at most once in [every],
  /// so a round's results are not on the laptop alone until the last one
  /// arrives. Called every few seconds while the event is open, not as a
  /// result is entered, and the slow part runs beside the app, so entering
  /// results stays as quick as ever. Each such copy takes the place of the
  /// one before it.
  Future<void> backupIfDue({
    Duration every = const Duration(minutes: 1),
  }) async {
    if (_closed ||
        _copying ||
        !_uncopied ||
        _browser ||
        event!.backupFolder.isEmpty ||
        (_sinceCopy.isRunning && _sinceCopy.elapsed < every)) {
      return;
    }
    final e = event!;
    _copying = true;
    try {
      final destination = _nextCopy(e);
      final lost = await repository.backupInBackground(destination);
      if (_closed) return;
      final last = repository.readPreference('lastBackup')?.split('|').first;
      if ((int.tryParse(last ?? '') ?? 0) > e.revision) {
        // The round was finished, and copied, meanwhile.
        _dropCopy(destination, e.backupFolder);
      } else {
        _copied(e, destination, lost, between: true);
      }
    } catch (error, stack) {
      if (_closed) return;
      _copyFailed(e, error, stack);
    } finally {
      _copying = false;
    }
    notifyListeners();
  }

  bool _copying = false;

  /// Makes one copy and says so, or why not, without telling listeners.
  /// [between] is a copy made during a round, kept until the next one.
  void _copyToFolder({bool between = false}) {
    final e = event!;
    try {
      final destination = _nextCopy(e);
      _copied(e, destination, repository.backup(destination), between: between);
    } catch (error, stack) {
      _copyFailed(e, error, stack);
    }
  }

  /// The name of a copy about to be made of [e]; throws when its folder
  /// cannot be used.
  String _nextCopy(Event e) {
    _sinceCopy
      ..reset()
      ..start();
    if (_backupFolderProblem(e.backupFolder) case final problem?) {
      throw TournamentException(problem);
    }
    return _backupDestination(e);
  }

  void _copied(
    Event e,
    String destination,
    String? lost, {
    required bool between,
  }) {
    final earlier = repository.readPreference(_betweenKey);
    repository.writePreference(
      'lastBackup',
      '${e.revision}|$destination|${DateTime.now().toUtc().toIso8601String()}'
          '|${repository.driveOf(e.backupFolder) ?? ''}',
    );
    if (event!.revision == e.revision) _uncopied = false;
    if (repository.readPreference('backupComputer') != thisComputer()) {
      repository.writePreference('backupComputer', thisComputer());
    }
    if (between) {
      repository.writePreference(_betweenKey, destination);
    } else if (earlier != null) {
      repository.deletePreference(_betweenKey);
    }
    if (earlier != null) _dropCopy(earlier, e.backupFolder);
    backupWarning = lost;
  }

  void _copyFailed(Event e, Object error, StackTrace stack) {
    // The event file is saved; a failed copy is a warning, not a failure.
    Diagnostics.record(
      'secondary backup',
      'failed',
      context: {'eventId': e.id, 'revision': e.revision},
      error: error,
      stack: stack,
    );
    backupWarning =
        'Backup failed; the event file itself is saved. ${plainMessage(error)}';
  }

  /// The copy made during a round that the next copy replaces.
  static const _betweenKey = 'betweenBackup';

  /// Removes a copy made during a round, now that a newer one is safe. Only
  /// a file this event made in this folder is ever removed.
  static void _dropCopy(String copy, String folder) {
    try {
      if (p.equals(p.dirname(copy), folder) && File(copy).existsSync()) {
        File(copy).deleteSync();
      }
    } on FileSystemException {
      // One copy too many is harmless.
    }
  }

  /// Closes the event file. Safe to call more than once, so an owner may
  /// release early and still dispose.
  void releaseResources() {
    if (_closed) return;
    // Results entered since the last copy go to the backup folder too.
    if (_uncopied && !_browser && event!.backupFolder.isNotEmpty) {
      _copyToFolder(between: true);
    }
    _closed = true;
    workspaceState.dispose();
    repository.close();
  }

  @override
  void dispose() {
    releaseResources();
    super.dispose();
  }
}
