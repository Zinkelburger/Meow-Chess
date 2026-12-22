// Boards are numbered from 1 however the sections fill up.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

Section section(String id, int players, int start, {bool paired = false}) =>
    Section(
      id: id,
      name: id,
      players: [for (var i = 0; i < players; i++) '$id$i'],
      boardStart: start,
      rounds: [if (paired) Round(number: 1, games: const [])],
    );

/// The board starts after the section [id] goes from its size in [before]
/// to [players].
List<int> grow(List<Section> before, String id, int players) => [
  for (final s in keepBoardRanges(
    before,
    [
      for (final s in before)
        s.id == id
            ? s.copy(players: [for (var i = 0; i < players; i++) '$id$i'])
            : s,
    ],
    {id},
  ))
    s.boardStart,
];

void main() {
  test('a section that grows pushes the ones after it down', () {
    final before = [section('a', 8, 1), section('b', 8, 5), section('c', 6, 9)];
    expect(grow(before, 'a', 17), [1, 10, 14]);
    // An odd player's bye takes no board, but the board is kept for them.
    expect(grow(before, 'b', 9), [1, 5, 10]);
    // Room enough: nobody moves.
    expect(grow(before, 'a', 7), [1, 5, 9]);
  });

  test('a gap the director left takes up the growth', () {
    final before = [section('a', 8, 1), section('b', 8, 20)];
    expect(grow(before, 'a', 16), [1, 20]);
    expect(grow(before, 'b', 30), [1, 20]);
  });

  test('sections made empty fill up in the order they are listed', () {
    var all = [section('a', 0, 1), section('b', 0, 1), section('c', 0, 1)];
    List<Section> put(String id, int n) => keepBoardRanges(
      all,
      [
        for (final s in all)
          s.id == id
              ? s.copy(players: [for (var i = 0; i < n; i++) '$id$i'])
              : s,
      ],
      {id},
    );
    all = put('b', 4);
    all = put('a', 6);
    all = put('c', 2);
    expect(all.map((s) => s.boardStart), [1, 4, 6]);
  });

  test('a section already paired keeps its boards; the grown one moves', () {
    final before = [section('a', 8, 1), section('b', 8, 5, paired: true)];
    expect(grow(before, 'a', 10), [9, 5]);
  });
}
