import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:web/web.dart' as web;

import 'application/diagnostics.dart';
import 'application/event_repository.dart' show EventFileDamaged;
import 'application/event_template.dart';
import 'application/failures.dart';
import 'application/tournament_controller.dart';
import 'application/tournament_controller_core.dart' show backupFileStem;
import 'domain/fide.dart' show fideModeDefault;
import 'domain/model.dart';
import 'domain/trf_read.dart';
import 'infrastructure/browser_download.dart';
import 'infrastructure/browser_library.dart';
import 'infrastructure/fide_cli.dart' show decodeTrf;
import 'infrastructure/proxy_client.dart';
import 'infrastructure/sqlite_event_repository.dart';
import 'infrastructure/sqlite_platform_web.dart';
import 'ui/brand.dart';
import 'ui/fide_mode.dart';
import 'ui/dialogs.dart';
import 'ui/select.dart';
import 'ui/theme.dart';
import 'ui/workspace.dart';

/// The browser version (docs/WEB.md): the desktop workspace over events kept
/// in this browser's IndexedDB. `scripts/build_web.sh` builds it.
Future<void> main() async {
  // Requests to other sites go through the hosting site's fetch function;
  // every http.Client() made inside this zone is that proxy.
  await http.runWithClient(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // Two tabs over the same IndexedDB would each keep their own copy of an
    // event and overwrite each other's changes, so only one tab may run.
    if (!await _claimThisTab()) {
      runApp(const _OtherTabOpen());
      return;
    }
    await initializeWebStorage();
    _keepSavesThroughLeaving();
    LicenseRegistry.addLicense(() async* {
      for (final font in ['Inter', 'SourceCodePro']) {
        yield LicenseEntryWithLineBreaks([
          font,
        ], await rootBundle.loadString('assets/fonts/LICENSE-$font.txt'));
      }
    });
    runApp(const MeowWebApp());
  }, () => ProxyClient(BrowserClient(), Uri.base.resolve('fetch')));
}

/// A save reaches IndexedDB a moment after it is made. Hiding or leaving the
/// page finishes any write still on its way, and the browser's own "leave
/// site?" question appears only if one is still unwritten at that instant.
void _keepSavesThroughLeaving() {
  void finish(web.Event _) => unawaited(flushWebStorage());
  web.document.addEventListener(
    'visibilitychange',
    ((web.Event event) {
      if (web.document.visibilityState == 'hidden') finish(event);
    }).toJS,
  );
  web.window.addEventListener('pagehide', finish.toJS);
  web.window.addEventListener(
    'beforeunload',
    ((web.Event event) {
      if (!webStoragePending) return;
      finish(event);
      event.preventDefault();
    }).toJS,
  );
}

/// Holds a Web Lock for as long as this tab is open; false when another tab
/// already holds it.
Future<bool> _claimThisTab() async {
  final claimed = Completer<bool>();
  try {
    web.window.navigator.locks.request(
      'meow-chess',
      web.LockOptions(ifAvailable: true),
      ((web.Lock? lock) {
        claimed.complete(lock != null);
        // Never settles, so the lock is released only when the tab closes.
        return lock == null ? null : Completer<JSAny?>().future.toJS;
      }).toJS,
    );
  } catch (cause, stack) {
    // No Web Locks (a very old browser): run without the guard.
    Diagnostics.record(
      'claim browser tab',
      'failed; running without the one-tab guard',
      error: cause,
      stack: stack,
    );
    if (!claimed.isCompleted) claimed.complete(true);
  }
  return claimed.future;
}

class _OtherTabOpen extends StatelessWidget {
  const _OtherTabOpen();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Meow-Chess',
    debugShowCheckedModeBanner: false,
    theme: meowTheme(Brightness.light),
    home: const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Text(
            'Meow-Chess is already open in another tab or window. Use that one, or close it and reload this page.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}

class MeowWebApp extends StatefulWidget {
  const MeowWebApp({super.key});
  @override
  State<MeowWebApp> createState() => _MeowWebAppState();
}

class _MeowWebAppState extends State<MeowWebApp> {
  static const _library = '/library.json', _settings = '/settings.json';

  TournamentController? controller;
  String? path, error;
  bool light = true;
  List<StoredEvent> events = [];
  final navigator = GlobalKey<NavigatorState>();
  final welcomeLogo = GlobalKey();
  bool launchComplete = false;

  /// Replaced controllers whose views have not unmounted yet.
  final _retiring = <TournamentController>{};

  @override
  void initState() {
    super.initState();
    if (_readLibrary()) {
      error =
          'The list of events in this browser was damaged. It has been rebuilt from the events themselves.';
      _saveLibrary();
    }
    webStorage.addListener(_storageChanged);
    try {
      if (readEventFile(_settings) case final bytes?) {
        final saved = jsonDecode(utf8.decode(bytes)) as Map;
        light = saved['theme'] != 'dark';
        fide = saved['fide'] as bool? ?? fideModeDefault;
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    webStorage.removeListener(_storageChanged);
    newName.dispose();
    startScroll.dispose();
    _closeRetiring();
    controller?.dispose();
    super.dispose();
  }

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
      writeEventFile(
        _settings,
        utf8.encode(
          jsonEncode({
            'theme': light ? 'light' : 'dark',
            if (fide != fideModeDefault) 'fide': fide,
          }),
        ),
      );
    } catch (_) {
      // The choice still applies now; it just will not be remembered.
    }
  }

  /// A save has been stored or refused, or the browser has answered about
  /// keeping the events: the open event says so, and the start screen too.
  void _storageChanged() {
    controller?.checkFile();
    final now = (webStorageRefusing, webStorageKept);
    if (mounted && (now != _storage || controller == null)) {
      setState(() => _storage = now);
    }
  }

  (bool, bool?) _storage = (false, webStorageKept);

  /// Lists every event in this browser as it is now; true when the saved
  /// list was damaged.
  bool _readLibrary() {
    final read = browserLibrary(
      readEventFile(_library),
      paths: storedEventPaths(),
      describe: SqliteEventRepository.summary,
    );
    events = read.events;
    return read.damaged;
  }

  void _saveLibrary() {
    try {
      writeEventFile(
        _library,
        utf8.encode(jsonEncode([for (final e in events) e.toJson()])),
      );
    } catch (e, stack) {
      Diagnostics.record(
        'remember browser events',
        'failed',
        error: e,
        stack: stack,
      );
    }
  }

  /// Lists [path] with what it holds now, and where it came from if it was
  /// just brought in.
  void _touch(String path, {String? uploadedFrom}) {
    _readLibrary();
    if (uploadedFrom != null) {
      events = [
        for (final e in events)
          e.path == path
              ? StoredEvent(
                  e.path,
                  e.name,
                  changed: e.changed,
                  uploadedFrom: uploadedFrom,
                  uploadedAt: DateTime.now(),
                  summary: e.summary,
                )
              : e,
      ];
    }
    _saveLibrary();
  }

  void _closeRetiring() {
    final retiring = _retiring.toList();
    _retiring.clear();
    for (final c in retiring) {
      c.dispose();
    }
  }

  /// Disposes [old] once its Workspace has unmounted, so views saving their
  /// state as they dispose still reach an open event.
  void _retire(TournamentController? old) {
    if (old == null) return;
    _retiring.add(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiring.remove(old)) old.dispose();
    });
  }

  /// Opens a stored event; false (with [error] set) when it cannot be read.
  bool open(String filename, {String? uploadedFrom}) {
    TournamentController? next;
    try {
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
      error = null;
      _touch(filename, uploadedFrom: uploadedFrom);
      if (mounted) setState(() {});
      return true;
    } catch (e, stack) {
      Diagnostics.record('open event', 'failed', error: e, stack: stack);
      if (next != controller) next?.dispose();
      setState(() {
        error = 'Could not open this event. ${plainMessage(e)}';
        damaged = e is EventFileDamaged && e.recoverable
            ? (path: filename, message: error!)
            : null;
      });
      return false;
    }
  }

  /// A stored event that is damaged but still holds the event as last saved.
  /// Offered for as long as [error] is about it.
  ({String path, String message})? damaged;

  /// Recovers it as a new stored event; the damaged one is only read.
  void recover(BuildContext context, String filename) {
    try {
      final target = _newPath();
      SqliteEventRepository.recover(filename, target);
      open(target);
    } catch (e, stack) {
      Diagnostics.record('recover event', 'failed', error: e, stack: stack);
      if (context.mounted) showFailure(context, e);
    }
  }

  void close() {
    if (path case final closing?) _touch(closing);
    _retire(controller);
    setState(() {
      controller = null;
      path = null;
      error = null;
    });
  }

  static String _newPath() => '/events/${const Uuid().v4()}.meow';

  static void _deleteDatabase(String path) {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      deleteEventFile('$path$suffix');
    }
  }

  /// Saves [event] as a new stored event and opens it.
  void _store(Event event, String action) {
    final target = _newPath();
    final fresh = TournamentController(SqliteEventRepository(target));
    try {
      fresh.change(action, event);
    } catch (_) {
      fresh.dispose();
      _deleteDatabase(target);
      rethrow;
    }
    fresh.dispose();
    open(target);
    unawaited(keepWebStorage());
  }

  /// The new event's name, entered below the start screen actions.
  bool naming = false;
  final newName = TextEditingController();

  /// Duplicate event: the stored event whose set-up the new one copies.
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

  /// What a template would copy, read once when it is chosen and only read.
  Event? templateSource(String path) {
    if (path == this.path) return controller?.event;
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
        );
      }
    }
    return _template;
  }

  Event? _template;
  String? _templateRead;

  /// The stored event whose row is asking "Delete?", if one is.
  String? deleting;

  void create(BuildContext context) {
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
      _templateRead = null;
      source = templateSource(templatePath!);
      if (source == null) {
        setState(
          () => error = 'That event could not be read, so nothing was copied.',
        );
        return;
      }
    }
    final target = _newPath();
    try {
      final fresh = TournamentController(SqliteEventRepository(target));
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
      } finally {
        fresh.dispose();
      }
      newName.clear();
      naming = false;
      templating = false;
      templatePath = null;
      open(target);
      unawaited(keepWebStorage());
    } catch (e, stack) {
      Diagnostics.record('create event', 'failed', error: e, stack: stack);
      _deleteDatabase(target);
      if (context.mounted) showFailure(context, e);
    }
  }

  /// Upload event: a .meow downloaded from here or saved by the desktop app
  /// becomes a new stored event. The file itself is never changed.
  Future<void> upload() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'Meow-Chess event', extensions: ['meow']),
        ],
      );
      if (file == null || !mounted) return;
      final target = _newPath();
      writeEventFile(target, _withoutWal(await file.readAsBytes()));
      if (!mounted) return;
      if (open(target, uploadedFrom: file.name)) {
        unawaited(keepWebStorage());
      } else {
        _deleteDatabase(target);
      }
    } catch (e, stack) {
      Diagnostics.record('upload event', 'failed', error: e, stack: stack);
      if (mounted) _notify('Could not upload this event. ${plainMessage(e)}');
    }
  }

  /// The desktop app keeps events in WAL mode, which needs shared memory the
  /// browser's SQLite lacks. A closed desktop event has no pending WAL, so its
  /// header can say rollback journal instead, as `PRAGMA journal_mode=DELETE`
  /// would write it (file format bytes 18 and 19).
  static Uint8List _withoutWal(Uint8List bytes) {
    const magic = 'SQLite format 3\u0000';
    if (bytes.length < 100 ||
        String.fromCharCodes(bytes.sublist(0, 16)) != magic ||
        bytes[18] != 2) {
      return bytes;
    }
    return Uint8List.fromList(bytes)
      ..[18] = 1
      ..[19] = 1;
  }

  /// Import FIDE report: a TRF becomes a new event with one FIDE-rated
  /// section; what Meow-Chess cannot keep is listed in the event's notes.
  Future<void> importTrf(BuildContext context) async {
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
        TrfFile.parse(decodeTrf(await file.readAsBytes())),
        newId: const Uuid().v4,
        today: DateTime.now().toIso8601String().substring(0, 10),
      );
      var event = imported.event;
      if (imported.warnings.isNotEmpty) {
        event = event.copy(
          notes: [
            'Imported from ${file.name}. Not carried over:',
            for (final w in imported.warnings) '- $w',
          ].join('\n'),
        );
      }
      if (!mounted) return;
      _store(event, 'Import ${file.name}');
      if (imported.warnings.isNotEmpty) {
        _notify(
          'Imported. ${imported.warnings.length} ${imported.warnings.length == 1 ? 'thing' : 'things'} could not be carried over; the event notes list them.',
        );
      }
    } catch (e, stack) {
      Diagnostics.record('import TRF', 'failed', error: e, stack: stack);
      if (context.mounted) {
        final why = e is TrfFormatException ? '$e.' : plainMessage(e);
        showFailure(context, 'Could not import this file. $why');
      }
    }
  }

  /// Download: a verified copy of a stored event, which the desktop app or
  /// another browser can open.
  void download(BuildContext context, StoredEvent stored) {
    try {
      final List<int> bytes;
      if (stored.path == path && controller != null) {
        bytes = controller!.repository.snapshotBytes();
      } else {
        final repository = SqliteEventRepository(stored.path);
        try {
          bytes = repository.snapshotBytes();
        } finally {
          repository.close();
        }
      }
      final revision = stored.summary?.revision;
      downloadFile(
        '${backupFileStem(stored.name)}'
        '${revision == null ? '' : '-r$revision'}.meow',
        bytes,
      );
    } catch (e, stack) {
      Diagnostics.record('download event', 'failed', error: e, stack: stack);
      showFailure(context, 'Could not download this event. ${plainMessage(e)}');
    }
  }

  /// Removes a stored event, once its row's own Delete has confirmed it.
  void delete(BuildContext context, StoredEvent stored) {
    try {
      _closeRetiring();
      _deleteDatabase(stored.path);
      setState(() {
        deleting = null;
        events.removeWhere((e) => e.path == stored.path);
      });
      _saveLibrary();
    } catch (e, stack) {
      Diagnostics.record('delete event', 'failed', error: e, stack: stack);
      if (context.mounted) showFailure(context, e);
    }
  }

  void _notify(String message) {
    final context = navigator.currentContext;
    if (context != null && context.mounted) showFailure(context, message);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: 'Meow-Chess',
    debugShowCheckedModeBanner: false,
    theme: meowTheme(Brightness.light),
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
            path: 'In this browser',
            storage: webStorage,
            onClose: close,
            onTheme: toggleTheme,
          )
        : Builder(builder: _startScreen),
  );

  Widget _startScreen(BuildContext context) {
    final muted = TextStyle(
      fontSize: 13,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Scaffold(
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
                      FilledButton.icon(
                        onPressed: () => setState(() {
                          naming = true;
                          templating = false;
                          templatePath = null;
                          error = null;
                        }),
                        icon: const Icon(Icons.add),
                        label: const Text('New tournament'),
                      ),
                      if (events.isNotEmpty)
                        OutlinedButton.icon(
                          key: const ValueKey('new-event-like'),
                          onPressed: () =>
                              duplicate(templatePath ?? events.first.path),
                          icon: const Icon(Icons.copy_outlined),
                          label: const Text('Duplicate event…'),
                        ),
                      OutlinedButton.icon(
                        onPressed: upload,
                        icon: const Icon(Icons.upload_outlined),
                        label: const Text('Upload event'),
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
                                key: const ValueKey('new-event-template'),
                                label: 'Event to duplicate',
                                value: templatePath ?? '',
                                options: [
                                  for (final stored in events)
                                    SelectOption(stored.path, stored.name),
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
                            ),
                          ),
                          FilledButton(
                            onPressed: () => create(context),
                            child: const Text('Create'),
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
                            key: const ValueKey('new-event-template-note'),
                            style: muted,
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
                  if (damaged != null &&
                      error == damaged!.message &&
                      eventFileExists(damaged!.path))
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: () => recover(context, damaged!.path),
                          child: const Text('Recover as a new event'),
                        ),
                      ),
                    ),
                  const SizedBox(height: 48),
                  Text(
                    'Events in this browser',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Events are saved in this browser as you work, and nowhere else. Download a copy after each round to keep it safe; a copy also opens in the Meow-Chess desktop app.'
                    '${webStorageKept == false ? ' This browser may delete them by itself when it is short of space.' : ''}',
                    style: muted,
                  ),
                  if (webStorageRefusing)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        'This browser is out of space for events. Changes are only in this tab until there is room: keep it open, download a copy of the events marked “Not stored yet”, and delete events you no longer need.',
                        key: const ValueKey('storage-refused'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (events.isEmpty) Text('None yet.', style: muted),
                  for (final stored in events)
                    Card(
                      child: deleting == stored.path
                          // The row asks in place; nothing opens over the list.
                          ? ListTile(
                              key: ValueKey('confirm-delete-${stored.path}'),
                              leading: const Icon(Icons.delete_outline),
                              title: Text('Delete ${stored.name}?'),
                              subtitle: Text(
                                '${stored.describe(DateTime.now())} · Download a copy first if you may need it again.',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () => delete(context, stored),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    ),
                                    child: const Text('Delete'),
                                  ),
                                  TextButton(
                                    autofocus: true,
                                    onPressed: () =>
                                        setState(() => deleting = null),
                                    child: const Text('Keep'),
                                  ),
                                ],
                              ),
                            )
                          : ListTile(
                              leading: const Icon(Icons.description_outlined),
                              title: Text(stored.name),
                              subtitle: Text(
                                [
                                  if (eventFileRefused(stored.path))
                                    'Not stored yet',
                                  stored.describe(DateTime.now()),
                                ].join(' · '),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Download a copy',
                                    icon: const Icon(
                                      Icons.download_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () => download(context, stored),
                                  ),
                                  IconButton(
                                    tooltip: 'Duplicate event',
                                    icon: const Icon(
                                      Icons.copy_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () => duplicate(stored.path),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete from this browser',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                    onPressed: () =>
                                        setState(() => deleting = stored.path),
                                  ),
                                ],
                              ),
                              onTap: () => open(stored.path),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
