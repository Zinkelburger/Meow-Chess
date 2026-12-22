import 'dart:convert';

import '../application/diagnostics.dart';
import '../domain/model.dart' show Json;
import 'sqlite_event_repository.dart' show EventSummary;

/// One event kept in the browser, as the start screen lists it.
class StoredEvent {
  const StoredEvent(
    this.path,
    this.name, {
    this.changed,
    this.uploadedFrom,
    this.uploadedAt,
    this.summary,
  });

  /// Its database among the stored files.
  final String path;
  final String name;

  /// When it was last saved; opening it does not count.
  final DateTime? changed;

  /// The file it was brought in from and when; null when it was made here.
  final String? uploadedFrom;
  final DateTime? uploadedAt;

  /// What is in it; null when it cannot be read.
  final EventSummary? summary;

  /// `changed` and `name` are written for versions up to 1.6, which read
  /// them from here; this one asks the event itself.
  Json toJson() => {
    'path': path,
    'name': name,
    'changed': (changed ?? DateTime(2000)).toIso8601String(),
    'uploadedFrom': ?uploadedFrom,
    'uploadedAt': ?uploadedAt?.toIso8601String(),
  };

  static StoredEvent fromJson(Json json) => StoredEvent(
    json['path'] as String,
    json['name'] as String,
    changed: DateTime.tryParse('${json['changed']}'),
    uploadedFrom: json['uploadedFrom'] as String?,
    uploadedAt: DateTime.tryParse('${json['uploadedAt']}'),
  );

  /// What tells it apart from another copy of the same event: when it last
  /// changed, how far it has got, and where it came from.
  String describe(DateTime now) => [
    if (changed case final t?)
      'Changed ${_when(t.toLocal(), now)}'
    else
      'Could not be read',
    if (summary case final s?)
      [
        '${s.players} ${s.players == 1 ? 'player' : 'players'}',
        if (s.rounds > 0) 'round ${s.rounds}',
        'revision ${s.revision}',
      ].join(', '),
    if (uploadedFrom case final file?)
      'Uploaded${uploadedAt == null ? '' : ' ${_when(uploadedAt!.toLocal(), now)}'} from $file',
  ].join(' · ');

  static String _when(DateTime t, DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return t.year == now.year && t.month == now.month && t.day == now.day
        ? 'today ${two(t.hour)}:${two(t.minute)}'
        : '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}

/// The events in this browser: every database in [paths], whatever the saved
/// list in [bytes] says. The list only adds where an event came from, so a
/// list that is damaged, or was written before an event was, never hides
/// one. [describe] reads an event's summary: null for a database with no
/// event in it, and it throws for one that cannot be read. [damaged] says
/// the list itself could not be read. Latest change first.
({List<StoredEvent> events, bool damaged}) browserLibrary(
  List<int>? bytes, {
  required Iterable<String> paths,
  required EventSummary? Function(String path) describe,
}) {
  final listed = <String, StoredEvent>{};
  var damaged = false;
  if (bytes != null) {
    try {
      for (final json in jsonDecode(utf8.decode(bytes)) as List) {
        final event = StoredEvent.fromJson(json as Json);
        listed[event.path] = event;
      }
    } catch (error, stack) {
      damaged = true;
      Diagnostics.record(
        'read event list',
        'failed; rebuilt from the stored events',
        error: error,
        stack: stack,
      );
    }
  }
  final events = <StoredEvent>[];
  for (final path in paths) {
    final entry = listed[path];
    EventSummary? summary;
    try {
      summary = describe(path);
      // Left by a creation that was cut short: nothing in it to list.
      if (summary == null) continue;
    } catch (error, stack) {
      Diagnostics.record(
        'read stored event',
        'failed',
        error: error,
        stack: stack,
        context: {'path': path},
      );
    }
    events.add(
      StoredEvent(
        path,
        summary?.name ?? entry?.name ?? 'Event that could not be read',
        changed: summary == null
            ? null
            : DateTime.tryParse(summary.lastSaved ?? '') ?? entry?.changed,
        uploadedFrom: entry?.uploadedFrom,
        uploadedAt: entry?.uploadedAt,
        summary: summary,
      ),
    );
  }
  final never = DateTime(1970);
  events.sort((a, b) => (b.changed ?? never).compareTo(a.changed ?? never));
  return (events: events, damaged: damaged);
}
