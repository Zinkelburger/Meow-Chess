// Boards are numbered from 1 however the sections fill up.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/model.dart';

/// [paired] has a round under way, on its first board; [played] has finished
/// one.
Section section(
  String id,
  int players,
  int start, {
  bool paired = false,
  bool played = false,
}) => Section(
  id: id,
  name: id,
  players: [for (var i = 0; i < players; i++) '$id$i'],
  plannedRounds: 4,
  boardStart: start,
  rounds: [
    if (paired || played)
      Round(
        number: 1,
        games: [
          Game(
            id: '$id-g',
            white: '${id}0',
            black: '${id}1',
            board: start,
            outcome: played ? Outcome.whiteWin : Outcome.unreported,
          ),
        ],
      ),
  ],
);

/// The board starts after the section [id] goes from its size in [before]
/// to [players].
List<int> grow(
  List<Section> before,
  String id,
  int players, {
  Set<String> out = const {},
}) => [
  for (final s in keepBoardRanges(
    before,
    [
      for (final s in before)
        s.id == id
            ? s.copy(players: [for (var i = 0; i < players; i++) '$id$i'])
            : s,
    ],
    {id},
    out: out,
  ))
    s.boardStart,
];

void main() {
  test('a section that grows pushes the ones after it down', () {
    final before = [section('a', 8, 1), section('b', 8, 5), section('c', 6, 9)];
    expect(grow(before, 'a', 17), [1, 10, 14]);
    // An odd player's bye takes no board, but there is room for one more.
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

  test('a late entry who adds no game moves nothing', () {
    final before = [
      section('a', 4, 1, paired: true),
      section('b', 4, 3, paired: true),
    ];
    expect(grow(before, 'a', 5), [1, 3]);
    expect(grow(before, 'a', 6), [5, 3]);
    // Nor when they take the place of a player who has withdrawn.
    expect(grow(before, 'a', 6, out: {'a0'}), [1, 3]);
    expect(grow(before, 'a', 7, out: {'a0'}), [5, 3]);
  });

  test('the player who makes an odd section even moves nothing', () {
    // Laid out as they were entered: 7 players have boards 1 to 4.
    final empty = [section('a', 0, 1), section('b', 0, 1)];
    final a = keepBoardRanges(empty, [section('a', 7, 1), empty.last], {'a'});
    final both = keepBoardRanges(a, [a.first, section('b', 4, 1)], {'b'});
    expect(both.map((s) => s.boardStart), [1, 5]);
    final during = [
      section('a', 7, 1, paired: true),
      section('b', 4, 5, paired: true),
    ];
    expect(grow(during, 'a', 8), [1, 5]);
    expect(grow(during, 'a', 9), [1, 5]);
    expect(grow(during, 'a', 10), [7, 5]);
  });

  test(
    'between rounds a paired section moves only for games, not for room',
    () {
      final played = [
        section('a', 4, 1, played: true),
        section('b', 4, 3, played: true),
        section('c', 4, 6, played: true),
      ];
      expect(grow(played, 'a', 5), [1, 3, 6]);
      // b moves for a's third game, and still ends before c.
      expect(grow(played, 'a', 6), [1, 4, 6]);
      // A section nobody has been paired in makes room at once.
      expect(grow([played.first, section('b', 4, 3)], 'a', 5), [1, 4]);
    },
  );

  test('a section grows round boards still being played on', () {
    // b has moved to boards 7 to 9 with its round 1 still on 3 and 4.
    final before = [
      section('a', 4, 1, played: true),
      section('b', 6, 7).copy(rounds: section('b', 4, 3, paired: true).rounds),
      section('c', 4, 5, paired: true),
    ];
    expect(grow(before, 'a', 5), [1, 7, 5]);
    expect(grow(before, 'a', 6), [10, 7, 5]);
  });

  test('a reinstated player gets a board nobody else has', () {
    Event event(int players) => Event(
      id: 'e',
      name: 'Two sections',
      date: '2026-10-09',
      players: [
        for (var i = 0; i < 6; i++) Player(id: 'a$i', name: 'a$i'),
        for (var i = 0; i < 4; i++) Player(id: 'b$i', name: 'b$i'),
      ].map((p) => p.id == 'a0' ? p.copy(withdrawn: true) : p).toList(),
      sections: [
        section('a', players, 1, paired: true),
        section('b', 4, 3, paired: true),
      ],
    );
    List<int> starts(Event e) => [
      for (final s in boardsForReinstated(e, {'a0'})) s.boardStart,
    ];
    expect(starts(event(5)), [1, 3]);
    expect(starts(event(6)), [5, 3]);
  });

  test('between rounds the sections after a grown one move down, paired or '
      'not', () {
    final before = [
      section('a', 4, 1, played: true),
      section('b', 5, 3, played: true),
      section('c', 4, 5, played: true),
    ];
    expect(grow(before, 'a', 5), [1, 3, 5]);
    // b needs boards 4 and 5; as c has to move, b keeps room for a sixth.
    expect(grow(before, 'a', 6), [1, 4, 7]);
    // With a round under way anywhere, players keep the boards they know.
    final during = [...before.take(2), section('c', 4, 5, paired: true)];
    expect(grow(during, 'a', 6), [7, 3, 5]);
  });
}
