import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../application/event_repository.dart';
import 'browser_download.dart';
import 'native_file_replacement.dart';
import 'sqlite_event_repository.dart';

/// Save-dialog destinations have replacement approval and a file access grant.
/// SQLite still owns snapshot creation, validation, and replacement protection.
/// What the copy lacks, in a director's words, or null for a full copy.
Future<String?> saveSelectedEvent(
  EventRepository repository,
  String destination,
) async {
  if (kIsWeb) {
    downloadFile(p.basename(destination), repository.snapshotBytes());
    return null;
  }
  if (defaultTargetPlatform != TargetPlatform.macOS) {
    return repository.backup(destination, replaceExisting: true);
  }
  SqliteEventRepository.validateBackupDestination(destination);
  final replaceExisting = File(destination).existsSync();
  final staging = await NativeFileReplacement.prepare(destination);
  try {
    final lost = repository.backup(staging.file.path);
    await SqliteEventRepository.replaceBackup(
      destination,
      (replaceExisting) => staging.publish(replaceExisting: replaceExisting),
      replaceExisting: replaceExisting,
    );
    return lost;
  } finally {
    staging.dispose();
  }
}
