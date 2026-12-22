import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/infrastructure/browser_library.dart';
import 'package:meow_chess/infrastructure/sqlite_event_repository.dart';
import 'package:path/path.dart' as p;

import '../support.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('meow-library-'));
  tearDown(() => directory.deleteSync(recursive: true));

  String made(String name, String event) {
    final path = p.join(directory.path, name);
    final c = fixture(path: path);
    c.change('Rename', c.event!.copy(name: event));
    c.dispose();
    return path;
  }

  final now = DateTime(2026, 12, 21, 18);

  test('a damaged list hides no event', () {
    final a = made('a.meow', 'Spring Open'), b = made('b.meow', 'Quads');
    for (final (list, damaged) in [
      (null, false),
      (<int>[], true),
      (utf8.encode('[{"path":"$a","na'), true),
      // Written before the second event was made.
      (
        utf8.encode(jsonEncode([StoredEvent(a, 'Spring Open').toJson()])),
        false,
      ),
    ]) {
      final read = browserLibrary(
        list,
        paths: [a, b],
        describe: SqliteEventRepository.summary,
      );
      expect(read.events.map((e) => e.name).toSet(), {'Spring Open', 'Quads'});
      expect(read.damaged, damaged);
    }
  });

  test('an event that cannot be read is still listed, an empty one is not', () {
    final bad = p.join(directory.path, 'bad.meow');
    File(bad).writeAsBytesSync(List.filled(9000, 7));
    final empty = p.join(directory.path, 'empty.meow');
    SqliteEventRepository(empty).close();
    final read = browserLibrary(
      utf8.encode(jsonEncode([StoredEvent(bad, 'Winter Open').toJson()])),
      paths: [bad, empty],
      describe: SqliteEventRepository.summary,
    );
    expect(read.events.single.name, 'Winter Open');
    expect(read.events.single.describe(now), contains('Could not be read'));
  });

  test('an uploaded copy can be told from the original', () {
    final original = made('a.meow', 'Spring Open');
    final copy = File(original).copySync(p.join(directory.path, 'c.meow')).path;
    final list = utf8.encode(
      jsonEncode([
        StoredEvent(original, 'Spring Open').toJson(),
        StoredEvent(
          copy,
          'Spring Open',
          uploadedFrom: 'spring-open-r4.meow',
          uploadedAt: DateTime(2026, 12, 21, 15, 58),
        ).toJson(),
      ]),
    );
    final rows = {
      for (final e in browserLibrary(
        list,
        paths: [original, copy],
        describe: SqliteEventRepository.summary,
      ).events)
        e.path: e.describe(now),
    };
    expect(rows[original], isNot(rows[copy]));
    expect(
      rows[copy],
      contains('Uploaded today 15:58 from spring-open-r4.meow'),
    );
    expect(rows[original], isNot(contains('Uploaded')));
    expect(rows[original], contains('8 players'));
  });

  test('"Changed" is the last save, not the last opening', () async {
    final path = made('a.meow', 'Spring Open');
    DateTime changed() => browserLibrary(
      null,
      paths: [path],
      describe: SqliteEventRepository.summary,
    ).events.single.changed!;
    final saved = changed();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    SqliteEventRepository(path).close();
    expect(changed(), saved);
    // Up to date while the event is open, with nothing closed or noted.
    final repository = SqliteEventRepository(path);
    addTearDown(repository.close);
    final event = repository.load()!;
    repository.commit(
      event.copy(name: 'Later'),
      expectedRevision: event.revision,
      action: 'Rename',
    );
    expect(changed().isAfter(saved), isTrue);
    expect(SqliteEventRepository.summary(path)!.name, 'Later');
  });
}
