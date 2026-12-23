import 'dart:convert';

import 'package:archive/archive.dart' show getCrc32;

import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/trf.dart' show pairingController;
import '../infrastructure/dbf_export.dart';
import '../infrastructure/fide_export.dart';
import 'awards_view.dart' show handedOutChanged;

/// Where the event file keeps what a rating report last saved: the folder, the
/// revision, and a check of the contents. Older versions kept no check, so for
/// their files any later revision counts as a change.
const usChessFiles = 'lastExport', fideFiles = 'lastFideExport';

/// A check of what the files of [report] hold for an event, worked out once
/// per saved event: Export redraws for much that is not in them.
final _contents = Expando<Map<String, String>>('rating file contents');
String _contentsOf(Event e, String report) =>
    (_contents[e] ??= {})[report] ??= _check(e, report);

String _check(Event e, String report) {
  // The program names its version in the files; an update of the program
  // changes nothing that is rated.
  String check(String text) => getCrc32(
    utf8.encode(
      text
          .replaceAll('MEOW $appVersion'.padRight(10), '')
          .replaceAll(pairingController, ''),
    ),
  ).toRadixString(16);
  try {
    final files = report == usChessFiles
        ? ratingPackage(e).values.map(String.fromCharCodes)
        : fideReport(e).entries.map((f) => '${f.key} ${f.value}');
    return 'c${files.map(check).join('-')}';
  } on TournamentException {
    // They cannot be made as the event stands, so they are not the same.
    return '';
  }
}

/// Notes that the files of [report] were saved to [path] from [event].
void recordSavedFiles(
  TournamentController c,
  String report,
  String path,
  Event event,
) => c.repository.writePreference(
  report,
  '$path|${event.revision}|${_contentsOf(event, report)}',
);

/// Where the files of [report] were last saved, and whether they still say
/// what the event says; null when none were.
({String path, bool current})? savedFiles(
  TournamentController c,
  String report,
) {
  final saved = c.repository.readPreference(report);
  if (saved == null) return null;
  final parts = RegExp(
    r'^(.*)\|(\d+)(?:\|(c[0-9a-f-]*))?$',
    dotAll: true,
  ).firstMatch(saved);
  if (parts == null) return (path: saved, current: false);
  final e = c.event!;
  return (
    path: parts[1]!,
    current:
        parts[2] == '${e.revision}' ||
        parts[3] != null && parts[3] == _contentsOf(e, report),
  );
}

/// What a change to the event left to put right on Export: awards already
/// handed out (in section [sectionId], or anywhere) and files already saved.
List<String> exportFollowUps(TournamentController c, {String? sectionId}) => [
  if (handedOutChanged(c, sectionId: sectionId))
    'Awards already handed out have changed.',
  if ([
    usChessFiles,
    fideFiles,
  ].any((report) => savedFiles(c, report)?.current == false))
    'The saved rating files are out of date.',
];
