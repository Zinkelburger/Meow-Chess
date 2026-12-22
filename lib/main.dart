import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'application/diagnostics.dart';
import 'infrastructure/diagnostic_log.dart';
import 'infrastructure/event_folder.dart';
import 'infrastructure/event_save.dart';
import 'infrastructure/file_access.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';
import 'application/event_repository.dart' show EventFileDamaged;
import 'application/event_template.dart';
import 'application/failures.dart';
import 'application/tournament_controller.dart';
import 'domain/fide.dart' show fideModeDefault;
import 'domain/model.dart';
import 'domain/trf_read.dart';
import 'infrastructure/fide_cli.dart';
import 'infrastructure/native_file_requests.dart';
import 'infrastructure/remembered_printing.dart';
import 'infrastructure/sqlite_event_repository.dart';
import 'infrastructure/save_location.dart' show chooseSaveLocation, fileStem;
import 'ui/brand.dart';
import 'ui/fide_mode.dart';
import 'ui/desktop_window.dart';
import 'ui/dialogs.dart';
import 'ui/select.dart';
import 'ui/theme.dart';
import 'ui/workspace.dart';

Future<void> main(List<String> args) async {
  // The FIDE checker and generator run from the command line without the
  // window: `meow_chess -check file.trf` (TEC Manual 3.9.4).
  if (args.isNotEmpty && isFideCliCommand(args.first)) {
    exit(await runFideCli(args));
  }
  WidgetsFlutterBinding.ensureInitialized();
  // The printers this install can see, for support and for the Flatpak check
  // in CI: a sandbox can hide them from the app but not from the OS.
  if (args.contains('--list-printers')) {
    try {
      final found = await Printing.listPrinters().timeout(
        const Duration(seconds: 20),
      );
      for (final p in found) {
        stdout.writeln(
          jsonEncode({'name': p.name, 'available': p.isAvailable}),
        );
      }
      // exit() does not wait for stdout, and a pipe would get nothing.
      await stdout.flush();
    } on TimeoutException {
      stderr.writeln('The print service did not list printers in time.');
      exit(3);
    }
    exit(0);
  }
  final configured = Platform.environment['MEOW_DATA_DIR'];
  final directory = configured == null
      ? await getApplicationSupportDirectory()
      : Directory(configured);
  await directory.create(recursive: true);
  DiagnosticLog.initialize(directory);
  // New events go in Documents/Meow-Chess until the TD picks somewhere else,
  // so the first event is made without a folder window. A data directory set
  // for a test run keeps its events to itself.
  String? tournaments;
  try {
    tournaments = configured == null
        ? p.join((await getApplicationDocumentsDirectory()).path, 'Meow-Chess')
        : p.join(configured, 'Tournaments');
  } catch (error, stack) {
    // No Documents folder to be found: the first event asks where to go.
    Diagnostics.record(
      'find Documents folder',
      'failed',
      error: error,
      stack: stack,
    );
  }
  await restoreFileAccess();
  await RememberedPrinting.shared.loadPaper();
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    Diagnostics.record(
      'flutter',
      'failed',
      error: details.exception,
      stack: details.stack,
      context: {
        'library': details.library,
        'context': details.context?.toDescription(),
      },
    );
    previousFlutterError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Diagnostics.record(
      'unhandled async operation',
      'failed',
      error: error,
      stack: stack,
    );
    return true;
  };
  await initializeDesktopWindow();
  LicenseRegistry.addLicense(() async* {
    for (final font in ['Inter', 'SourceCodePro']) {
      yield LicenseEntryWithLineBreaks([
        font,
      ], await rootBundle.loadString('assets/fonts/LICENSE-$font.txt'));
    }
    // The FIDE Dutch engine compiled into the app (third_party/bbpPairings).
    yield LicenseEntryWithLineBreaks([
      'BBP Pairings',
    ], await rootBundle.loadString('assets/licenses/LICENSE-bbpPairings.txt'));
  });
  runApp(
    // A .meow named on the command line arrives through NativeFileRequests,
    // along with any double-clicked while the app is running.
    MeowApp(dataDirectory: directory, defaultTournamentsFolder: tournaments),
  );
}

class MeowApp extends StatefulWidget {
  const MeowApp({
    required this.dataDirectory,
    this.defaultTournamentsFolder,
    this.initialPath,
    super.key,
  });
  final Directory dataDirectory;

  /// Where new events get their folders until the TD chooses another place:
  /// Documents/Meow-Chess. Null when there is no such place, and the first
  /// new event asks instead.
  final String? defaultTournamentsFolder;

  /// An event to open at launch; tests use it in place of a desktop request.
  final String? initialPath;
  @override
  State<MeowApp> createState() => _MeowAppState();
}

class _MeowAppState extends State<MeowApp> {
  TournamentController? controller;
  String? path, error;
  bool light = true;
  List<String> recent = [];

  /// [recent] with each file's modification time, refreshed when the list
  /// changes, when an event closes and when the app resumes, so building the
  /// welcome screen does no file I/O.
  List<RecentEvent> recentEvents = const [];
  final navigator = GlobalKey<NavigatorState>();
  final welcomeLogo = GlobalKey();
  bool launchComplete = false;
  late final files = NativeFileRequests(open: openFromDesktop);

  /// Quitting closes the event, so its .meow holds every commit on its own.
  /// Coming back to the window is when a file moved in the file manager is
  /// first worth looking for.
  late final AppLifecycleListener exits;

  /// Looks every few seconds whether the open event's file is still where it
  /// was opened, so a moved or deleted file is reported before much is
  /// entered, not only at the next save.
  late final Timer fileWatch;

  /// Replaced controllers whose views have not unmounted yet.
  final _retiring = <TournamentController>{};
  File get library => File(p.join(widget.dataDirectory.path, 'library.json'));

  /// App-wide choices that outlive one event, such as the theme.
  File get settings => File(p.join(widget.dataDirectory.path, 'settings.json'));

  /// Where the TD chose to keep event folders; null until they choose, and
  /// [MeowApp.defaultTournamentsFolder] is used meanwhile.
  String? tournamentsFolder;

  /// Where the next new event's folder goes; null when it has to be asked.
  String? get newEventsFolder =>
      tournamentsFolder ?? widget.defaultTournamentsFolder;

  /// FIDE features, off unless turned on in Help (see [FideMode]).
  bool fide = fideModeDefault;

  void setFide(bool value) {
    setState(() => fide = value);
    _writeSettings();
  }

  void toggleTheme() {
    setState(() => light = !light);
    _writeSettings();
  }

  void _writeSettings() {
    try {
      settings.writeAsStringSync(
        jsonEncode({
          'theme': light ? 'light' : 'dark',
          if (fide != fideModeDefault) 'fide': fide,
          'tournamentsFolder': ?tournamentsFolder,
        }),
        flush: true,
      );
    } catch (_) {
      // The choice still applies now; it just will not be remembered.
    }
  }

  /// Asks where tournament folders go and remembers the answer. Null when
  /// the picker was cancelled.
  Future<String?> chooseTournamentsFolder() async {
    final folder = await getDirectoryPath(
      initialDirectory: _pickerStart(),
      confirmButtonText: 'Put tournaments here',
    );
    if (folder == null) return null;
    await rememberFileAccess(folder);
    if (mounted) setState(() => tournamentsFolder = folder);
    _writeSettings();
    return folder;
  }

  /// The folder window opens on the current tournaments folder, or the
  /// nearest folder above it that exists.
  String? _pickerStart() {
    var folder = newEventsFolder;
    while (folder != null && !Directory(folder).existsSync()) {
      final parent = p.dirname(folder);
      folder = parent == folder ? null : parent;
    }
    return folder;
  }

  /// Where a new event's folder goes. A folder the TD chose is used while it
  /// is still there; before any choice, Documents/Meow-Chess is made and
  /// used without asking. Only when neither can be used is the TD asked.
  Future<String?> _tournamentsFolder() async {
    final chosen = tournamentsFolder;
    if (chosen != null) {
      if (Directory(chosen).existsSync()) return chosen;
      return chooseTournamentsFolder();
    }
    final standard = widget.defaultTournamentsFolder;
    if (standard != null) {
      try {
        Directory(standard).createSync(recursive: true);
        return standard;
      } on FileSystemException catch (error, stack) {
        Diagnostics.record(
          'make tournaments folder',
          'failed',
          error: error,
          stack: stack,
          context: {'path': standard},
        );
      }
    }
    return chooseTournamentsFolder();
  }

  @override
  void initState() {
    super.initState();
    try {
      if (library.existsSync()) {
        recent = List<String>.from(
          jsonDecode(library.readAsStringSync()) as Iterable,
        );
      }
    } catch (cause, stack) {
      Diagnostics.record(
        'read recent events',
        'failed',
        error: cause,
        stack: stack,
      );
      error =
          'Recent-event list could not be read. Your event files are unaffected.';
    }
    _readRecentStamps();
    try {
      if (settings.existsSync()) {
        final saved = jsonDecode(settings.readAsStringSync()) as Map;
        light = saved['theme'] != 'dark';
        fide = saved['fide'] as bool? ?? fideModeDefault;
        tournamentsFolder = saved['tournamentsFolder'] as String?;
      }
    } catch (_) {}
    if (widget.initialPath != null) open(widget.initialPath!);
    files.start();
    exits = AppLifecycleListener(
      onResume: () {
        controller?.checkFile();
        // Event files may have changed in another program meanwhile.
        if (mounted && controller == null) setState(_readRecentStamps);
      },
      onExitRequested: () async {
        _closeForExit();
        return AppExitResponse.exit;
      },
    );
    fileWatch = Timer.periodic(const Duration(seconds: 10), (_) {
      controller?.checkFile();
      unawaited(controller?.backupIfDue());
    });
  }

  /// A .meow the desktop asked us to open. Dialogs belong to the event on
  /// screen, so they are closed before switching to another one.
  void openFromDesktop(String filename) {
    if (path != null && _samePath(filename, path!)) return;
    navigator.currentState?.popUntil((route) => route.isFirst);
    open(filename);
    if (error != null && controller != null) {
      // Shown over the event still open; the welcome screen must not repeat
      // it after that event is closed.
      final message = error!;
      error = null;
      final context = navigator.currentContext;
      if (context != null) showFailure(context, message);
    }
  }

  @override
  void dispose() {
    newName.dispose();
    startScroll.dispose();
    files.dispose();
    exits.dispose();
    fileWatch.cancel();
    _closeForExit();
    super.dispose();
  }

  void _closeForExit() {
    for (final keeper in _swissSys.values) {
      keeper.stop();
    }
    _swissSys.clear();
    _closeRetiring();
    controller?.dispose();
    controller = null;
  }

  void _closeRetiring() {
    final retiring = _retiring.toList();
    _retiring.clear();
    for (final c in retiring) {
      c.dispose();
    }
  }

  /// Disposes [old] once its Workspace has unmounted, so views saving their
  /// state as they dispose still reach an open event file.
  void _retire(TournamentController? old) {
    if (old == null) return;
    // The last change is written while the event file is still open.
    _swissSys.remove(old)?.stop();
    _retiring.add(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiring.remove(old)) old.dispose();
      // Back on the welcome screen, show the closed file's final save.
      if (mounted && controller == null) setState(_readRecentStamps);
    });
  }

  /// SwissSys files for a pairings screen, kept current in the event's own
  /// folder for as long as the event is open.
  void _keepSwissSysFiles(TournamentController c) {
    _swissSys.remove(c)?.stop();
    _swissSys[c] = _SwissSysKeeper(c);
  }

  final _swissSys = <TournamentController, _SwissSysKeeper>{};

  void _readRecentStamps() {
    recentEvents = [for (final filename in recent) RecentEvent.read(filename)];
  }

  void open(String filename) {
    TournamentController? next;
    var opened = false;
    try {
      if (!File(filename).existsSync()) {
        throw const FileSystemException('Event file not found');
      }
      // Reopening an event just closed, before its views unmounted.
      if (_retiring.isNotEmpty && SqliteEventRepository.ownsPath(filename)) {
        _closeRetiring();
      }
      next = TournamentController(SqliteEventRepository(filename));
      if (next.event == null) {
        throw const FormatException('This file has no Meow-Chess event.');
      }
      _retire(controller);
      controller = next;
      path = filename;
      _keepSwissSysFiles(next);
      error = null;
      recent = [
        filename,
        ...recent.where((x) => !_samePath(x, filename)),
      ].take(12).toList();
      _readRecentStamps();
      opened = true;
    } catch (e, stack) {
      Diagnostics.record('open event', 'failed', error: e, stack: stack);
      if (next != controller) next?.dispose();
      error = 'Could not open this event. ${plainMessage(e)}';
      damaged = e is EventFileDamaged && e.recoverable
          ? (path: filename, message: error!)
          : null;
    }
    if (opened) {
      try {
        library.writeAsStringSync(jsonEncode(recent), flush: true);
      } catch (e, stack) {
        // The event is open; only the recent list is not remembered.
        Diagnostics.record(
          'remember recent events',
          'failed',
          error: e,
          stack: stack,
        );
      }
    }
    if (mounted) setState(() {});
  }

  /// A damaged event file that still holds the event as last saved.
  /// Offered for as long as [error] is about it.
  ({String path, String message})? damaged;

  /// Recover into a new file: the damaged one is only read.
  Future<void> recover(BuildContext context, String filename) async {
    try {
      final location = await chooseSaveLocation(
        suggestedName: '${p.basenameWithoutExtension(filename)}-recovered.meow',
      );
      if (location == null || !mounted) return;
      SqliteEventRepository.recover(filename, location.path);
      open(location.path);
    } catch (e, stack) {
      Diagnostics.record('recover event', 'failed', error: e, stack: stack);
      if (context.mounted) showFailure(context, e);
    }
  }

  /// The new event's name, entered below the welcome screen actions.
  bool naming = false;
  final newName = TextEditingController();

  /// Duplicate event: the recent event whose set-up the new one copies, or
  /// null for a plain new event. [templating] shows the chooser.
  bool templating = false;
  String? templatePath;

  final startScroll = ScrollController();

  /// Duplicate event: opens the name form at the top of the start screen,
  /// set to copy the set-up of the event at [path].
  void duplicate(String path) {
    setState(() {
      naming = true;
      templating = true;
      templatePath = path;
      _templateRead = null;
      error = null;
    });
    // A row far down the list would open the form out of sight.
    if (startScroll.hasClients) startScroll.jumpTo(0);
  }

  /// What a template would copy; null when its file is missing or
  /// unreadable. The file is read once when it is chosen, not on every
  /// redraw, and only read: looking at an event to copy its set-up never
  /// changes it, and never creates a file where one has gone.
  Event? templateSource(String path) {
    if (_templateRead != path) {
      _templateRead = path;
      try {
        _template = SqliteEventRepository.peek(path);
      } catch (e, stack) {
        _template = null;
        Diagnostics.record(
          'read event template',
          'failed',
          error: e,
          stack: stack,
          context: {'path': path},
        );
      }
    }
    return _template;
  }

  Event? _template;
  String? _templateRead;

  Future<void> create(BuildContext context) async {
    final name = newName.text.trim();
    if (name.isEmpty) {
      setState(() => error = 'Enter the event name.');
      return;
    }
    Event? source;
    if (templating) {
      if (templatePath == null) {
        setState(() => error = 'Choose the event to copy the set-up from.');
        return;
      }
      // Read again: the set-up copied is the file's as it is now.
      _templateRead = null;
      source = templateSource(templatePath!);
      if (source == null) {
        setState(
          () => error = 'That event could not be read, so nothing was copied.',
        );
        return;
      }
    }
    String? destination, folder;
    try {
      final parent = await _tournamentsFolder();
      if (parent == null || !context.mounted) return;
      // Each event gets a folder of its own, holding its .meow file and
      // everything saved from it.
      final made = createEventFolder(parent, name);
      // Only a folder made just now is removed if saving fails; an empty
      // one the director made ahead of time stays.
      if (made.created) folder = made.path;
      destination = p.join(made.path, '${fileStem(name)}.meow');
      final fresh = TournamentController(SqliteEventRepository(':memory:'));
      try {
        if (source == null) {
          fresh.create(name);
        } else {
          fresh.change(
            'Duplicate ${source.name}',
            templateFrom(
              source,
              name: name,
              date: DateTime.now().toIso8601String().substring(0, 10),
            ),
          );
        }
        markEventFolder(fresh.repository, p.dirname(destination));
        await saveSelectedEvent(fresh.repository, destination);
        Diagnostics.record(
          'create event file',
          'succeeded',
          context: {'path': destination},
        );
      } finally {
        fresh.dispose();
      }
      final remembered = await rememberFileAccess(destination);
      if (!mounted) return;
      newName.clear();
      naming = false;
      templating = false;
      templatePath = null;
      open(destination);
      if (!remembered && context.mounted) {
        showFailure(
          context,
          'The event was saved, but its access could not be remembered. Select it with Open event after restarting.',
        );
      }
    } catch (e, stack) {
      Diagnostics.record(
        'create event file',
        'failed',
        error: e,
        stack: stack,
        context: {'path': ?destination},
      );
      _removeIfEmpty(folder);
      if (context.mounted) showFailure(context, e);
    }
  }

  /// A new event's folder, when saving the event into it failed.
  void _removeIfEmpty(String? folder) {
    if (folder == null) return;
    try {
      final directory = Directory(folder);
      if (directory.existsSync() && directory.listSync().isEmpty) {
        directory.deleteSync();
      }
    } catch (_) {
      // An empty folder left behind is harmless.
    }
  }

  /// Takes an event off the recent list; the file itself is untouched.
  void forget(String filename) {
    setState(() {
      recent = recent.where((x) => !_samePath(x, filename)).toList();
      _readRecentStamps();
    });
    try {
      library.writeAsStringSync(jsonEncode(recent), flush: true);
    } catch (cause, stack) {
      // The entry is gone for now but returns at the next launch.
      Diagnostics.record(
        'save recent events',
        'failed',
        error: cause,
        stack: stack,
      );
    }
  }

  Future<void> reveal(BuildContext context, String filename) async {
    try {
      await files.reveal(File(filename).absolute.path);
    } catch (e, stack) {
      Diagnostics.record('reveal event file', 'failed', error: e, stack: stack);
      if (context.mounted) {
        showFailure(
          context,
          'Could not show this file in the file explorer. ${plainMessage(e)}',
        );
      }
    }
  }

  /// Open event: a picker or file-access failure is shown, never dropped as
  /// an unhandled async error.
  Future<void> choose() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'Meow-Chess event', extensions: ['meow']),
        ],
      );
      if (file == null) return;
      final remembered = await rememberFileAccess(file.path);
      if (!mounted) return;
      open(file.path);
      if (!remembered) {
        _notify(
          'The event can be opened now, but its access could not be remembered. Select it with Open event after restarting.',
        );
      }
    } catch (e, stack) {
      Diagnostics.record('choose event file', 'failed', error: e, stack: stack);
      if (mounted) _notify('Could not choose an event. ${plainMessage(e)}');
    }
  }

  /// Import FIDE report: a TRF (TRF26, TRF16 or TRF06) becomes a new event
  /// file with one FIDE-rated section, saved in a folder of its own. What the
  /// file holds that Meow-Chess cannot keep is listed in the event's notes.
  Future<void> importTrf(BuildContext context) async {
    String? destination, folder;
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'FIDE tournament report',
            extensions: ['trf', 'txt', 'fid'],
          ),
        ],
      );
      if (file == null) return;
      final imported = trfToEvent(
        TrfFile.parse(await readTrfFile(file.path)),
        newId: const Uuid().v4,
        today: DateTime.now().toIso8601String().substring(0, 10),
      );
      var event = imported.event;
      if (imported.warnings.isNotEmpty) {
        event = event.copy(
          notes: [
            'Imported from ${p.basename(file.path)}. Not carried over:',
            for (final w in imported.warnings) '- $w',
          ].join('\n'),
        );
      }
      if (!context.mounted) return;
      final parent = await _tournamentsFolder();
      if (parent == null || !context.mounted) return;
      final made = createEventFolder(parent, event.name);
      // Only a folder made just now is removed if saving fails; an empty
      // one the director made ahead of time stays.
      if (made.created) folder = made.path;
      destination = p.join(made.path, '${fileStem(event.name)}.meow');
      final fresh = TournamentController(SqliteEventRepository(':memory:'));
      try {
        fresh.change('Import ${p.basename(file.path)}', event);
        markEventFolder(fresh.repository, p.dirname(destination));
        await saveSelectedEvent(fresh.repository, destination);
      } finally {
        fresh.dispose();
      }
      Diagnostics.record(
        'import TRF',
        'succeeded',
        context: {'path': destination},
      );
      await rememberFileAccess(destination);
      if (!mounted) return;
      open(destination);
      if (imported.warnings.isNotEmpty) {
        _notify(
          'Imported. ${imported.warnings.length} ${imported.warnings.length == 1 ? 'thing' : 'things'} could not be carried over; the event notes list them.',
        );
      }
    } catch (e, stack) {
      Diagnostics.record(
        'import TRF',
        'failed',
        error: e,
        stack: stack,
        context: {'path': ?destination},
      );
      _removeIfEmpty(folder);
      if (context.mounted) {
        // A format problem names the line at fault.
        final why = e is TrfFormatException ? '$e.' : plainMessage(e);
        showFailure(context, 'Could not import this file. $why');
      }
    }
  }

  void _notify(String message) {
    final context = navigator.currentContext;
    if (context != null && context.mounted) showFailure(context, message);
  }

  void close() {
    _retire(controller);
    setState(() {
      controller = null;
      path = null;
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: 'Meow-Chess',
    debugShowCheckedModeBanner: false,
    theme: meowTheme(Brightness.light),
    // Switch light/dark instantly rather than cross-fading every colour.
    themeAnimationStyle: AnimationStyle.noAnimation,
    darkTheme: meowTheme(Brightness.dark),
    themeMode: light ? ThemeMode.light : ThemeMode.dark,
    builder: (context, child) => FideMode(
      on: fide,
      onChanged: setFide,
      child: LogoEntrance(
        targetKey: welcomeLogo,
        onComplete: () => setState(() => launchComplete = true),
        child: child!,
      ),
    ),
    home: controller != null
        ? Workspace(
            key: ValueKey(path),
            controller: controller!,
            path: path!,
            onClose: close,
            onTheme: toggleTheme,
            onOpenCopy: open,
          )
        : Builder(
            builder: (context) => Scaffold(
              body: SelectionArea(
                child: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: ListView(
                        controller: startScroll,
                        padding: const EdgeInsets.all(40),
                        children: [
                          WelcomeBrandHeader(
                            logoKey: welcomeLogo,
                            showLogo: launchComplete,
                            light: light,
                            onTheme: toggleTheme,
                          ),
                          const SizedBox(height: 32),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              // Filled until it is pressed; then Save below
                              // is the one next step.
                              (naming
                                  ? OutlinedButton.icon
                                  : FilledButton.icon)(
                                onPressed: () => setState(() {
                                  naming = true;
                                  templating = false;
                                  templatePath = null;
                                  error = null;
                                }),
                                icon: const Icon(Icons.add),
                                label: const Text('New tournament'),
                              ),
                              if (recent.isNotEmpty)
                                OutlinedButton.icon(
                                  key: const ValueKey('new-event-like'),
                                  onPressed: () =>
                                      duplicate(templatePath ?? recent.first),
                                  icon: const Icon(Icons.copy_outlined),
                                  label: const Text('Duplicate event…'),
                                ),
                              OutlinedButton.icon(
                                onPressed: choose,
                                icon: const Icon(Icons.folder_open),
                                label: const Text('Open event'),
                              ),
                              if (fide)
                                OutlinedButton.icon(
                                  key: const ValueKey('import-trf'),
                                  onPressed: () => importTrf(context),
                                  icon: const Icon(Icons.upload_file_outlined),
                                  label: const Text('Import FIDE report'),
                                ),
                            ],
                          ),
                          if (naming)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (templating)
                                    SizedBox(
                                      width: 320,
                                      child: PlainSelect<String>(
                                        key: const ValueKey(
                                          'new-event-template',
                                        ),
                                        label: 'Event to duplicate',
                                        value: templatePath ?? '',
                                        options: [
                                          for (final filename in recent)
                                            SelectOption(
                                              filename,
                                              p.basenameWithoutExtension(
                                                filename,
                                              ),
                                            ),
                                        ],
                                        onChanged: (v) => setState(() {
                                          templatePath = v;
                                          error = null;
                                        }),
                                      ),
                                    ),
                                  SizedBox(
                                    width: 320,
                                    child: TextField(
                                      key: const ValueKey('new-event-name'),
                                      controller: newName,
                                      autofocus: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Event name',
                                      ),
                                      onSubmitted: (_) => create(context),
                                      // The folder line below names it.
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  FilledButton(
                                    onPressed: () => create(context),
                                    child: const Text('Save'),
                                  ),
                                  TextButton(
                                    onPressed: () => setState(() {
                                      naming = false;
                                      templating = false;
                                      newName.clear();
                                    }),
                                    child: const Text('Cancel'),
                                  ),
                                ],
                              ),
                            ),
                          if (naming)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Wrap(
                                spacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    newEventsFolder == null
                                        ? 'Each event gets a folder of its '
                                              'own. Choose where they go.'
                                        : newName.text.trim().isEmpty
                                        ? 'Saved in a new folder in $newEventsFolder'
                                        : 'Saved in ${p.join(newEventsFolder!, eventFolderName(newName.text))}',
                                    key: const ValueKey('new-event-folder'),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  TextButton(
                                    key: const ValueKey(
                                      'choose-tournaments-folder',
                                    ),
                                    onPressed: () async {
                                      try {
                                        await chooseTournamentsFolder();
                                      } catch (e) {
                                        if (context.mounted) {
                                          showFailure(context, e);
                                        }
                                      }
                                    },
                                    child: Text(
                                      newEventsFolder == null
                                          ? 'Choose folder…'
                                          : 'Change…',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (naming && templating && templatePath != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Builder(
                                builder: (context) {
                                  final source = templateSource(templatePath!);
                                  return Text(
                                    source == null
                                        ? 'That event could not be read.'
                                        : templateNote(source),
                                    key: const ValueKey(
                                      'new-event-template-note',
                                    ),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  );
                                },
                              ),
                            ),
                          if (error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 24),
                              child: Text(
                                error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          if (damaged != null && error == damaged!.message)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton(
                                  key: const ValueKey('recover-event'),
                                  onPressed: () =>
                                      recover(context, damaged!.path),
                                  child: const Text('Recover into a new file…'),
                                ),
                              ),
                            ),
                          const SizedBox(height: 48),
                          if (recent.isNotEmpty) ...[
                            Text(
                              'Recent events',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            for (final entry in recentEvents)
                              Card(
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.description_outlined,
                                  ),
                                  title: Text(
                                    p.basenameWithoutExtension(entry.path),
                                  ),
                                  subtitle: Text(
                                    '${entry.describe(DateTime.now())} · ${entry.path}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    // With its file gone, taking the event off
                                    // the list is all that is left to do.
                                    children: entry.missing
                                        ? [
                                            IconButton(
                                              tooltip:
                                                  'Remove from recent events',
                                              icon: const Icon(
                                                Icons.close,
                                                size: 18,
                                              ),
                                              onPressed: () =>
                                                  forget(entry.path),
                                            ),
                                          ]
                                        : [
                                            IconButton(
                                              tooltip: 'View in file explorer',
                                              icon: const Icon(
                                                Icons.folder_open_outlined,
                                                size: 18,
                                              ),
                                              onPressed: () =>
                                                  reveal(context, entry.path),
                                            ),
                                            IconButton(
                                              tooltip: 'Duplicate event',
                                              icon: const Icon(
                                                Icons.copy_outlined,
                                                size: 18,
                                              ),
                                              onPressed: () =>
                                                  duplicate(entry.path),
                                            ),
                                          ],
                                  ),
                                  onTap: () => open(entry.path),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
  );
}

/// Whether two names reach the same file: symlinks resolved where the file
/// exists, and case-insensitive on Windows.
bool _samePath(String a, String b) {
  String canonical(String filename) {
    try {
      return File(filename).resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.normalize(p.absolute(filename));
    }
  }

  return p.equals(a, b) || p.equals(canonical(a), canonical(b));
}

/// One event on the recent list, with its file's modification time read when
/// the list was last refreshed, so building the welcome screen never touches
/// the disk.
@immutable
class RecentEvent {
  const RecentEvent(this.path, {this.modified, this.missing = false});

  /// Reads [path]'s modification time now. A missing file and an unreadable
  /// one are told apart, as the recent list shows them differently.
  factory RecentEvent.read(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) return RecentEvent(path, missing: true);
      return RecentEvent(path, modified: file.lastModifiedSync());
    } catch (_) {
      return RecentEvent(path);
    }
  }

  final String path;

  /// When the file last changed; null when it is missing or unreadable.
  final DateTime? modified;
  final bool missing;

  /// "Changed today 14:05", "Changed 2026-03-07", "File not found" or
  /// "Unreadable", relative to [now].
  String describe(DateTime now) {
    final t = modified;
    if (t == null) return missing ? 'File not found' : 'Unreadable';
    String two(int n) => n.toString().padLeft(2, '0');
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return 'Changed today ${two(t.hour)}:${two(t.minute)}';
    }
    return 'Changed ${t.year}-${two(t.month)}-${two(t.day)}';
  }
}

/// Keeps one open event's SwissSys files current. Every section's workbook
/// is rebuilt for an update, so a run of changes (results typed one after
/// another) is written once, a moment after the last, not on every key.
class _SwissSysKeeper {
  _SwissSysKeeper(this.c) : files = SwissSysFolderFiles(c.repository) {
    c.addListener(_changed);
    _write();
  }

  final TournamentController c;
  final SwissSysFolderFiles files;
  Timer? _timer;

  void _changed() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 750), _write);
  }

  void _write() {
    _timer = null;
    if (!c.closed && c.event != null) files.update(c.event!);
  }

  /// Writes a change still waiting, and stops following the event.
  void stop() {
    c.removeListener(_changed);
    if (_timer case final timer?) {
      timer.cancel();
      _write();
    }
  }
}
