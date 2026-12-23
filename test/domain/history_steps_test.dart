import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/history.dart';
import 'package:meow_chess/domain/model.dart';

const _names = ['Ann', 'Ben', 'Cal', 'Dee', 'Eve', 'Fay', 'Gus', 'Hal'];

/// One Swiss section with [rounds] posted: two boards each, no results.
Event _event({int rounds = 1}) => Event(
  id: 'e',
  name: 'History',
  date: '2026-12-21',
  players: [
    for (final name in _names) Player(id: name, name: name, rating: 1500),
  ],
  sections: [
    Section(
      id: 's',
      name: 'Open',
      format: Format.swiss,
      players: _names.take(4).toList(),
      plannedRounds: 3,
      rounds: [
        for (var r = 1; r <= rounds; r++)
          Round(
            number: r,
            games: [
              Game(id: '$r-1', white: 'Ann', black: 'Ben', board: 1),
              Game(id: '$r-2', white: 'Cal', black: 'Dee', board: 2),
            ],
          ),
      ],
    ),
  ],
);

Event _with(Event e, String id, Game Function(Game) change, {int? keep}) =>
    e.copy(
      sections: [
        for (final s in e.sections)
          s.copy(
            rounds: [
              for (final r in s.rounds.take(keep ?? s.rounds.length))
                r.copy(
                  games: [for (final g in r.games) g.id == id ? change(g) : g],
                ),
            ],
          ),
      ],
    );

Event _result(Event e, String id, Outcome outcome, {int? keep}) =>
    _with(e, id, (g) => g.copy(outcome: outcome), keep: keep);

void main() {
  group('taking back one earlier result', () {
    final before = _event();
    final after = _result(before, '1-1', Outcome.whiteWin);

    test('is offered while the board still shows that result', () {
      final current = _result(after, '1-2', Outcome.draw);
      expect(reversibleResult(before, after, current), (
        gameId: '1-1',
        outcome: Outcome.unreported,
      ));
    });

    test('is not offered once the result has been corrected', () {
      final corrected = _result(after, '1-1', Outcome.blackWin);
      expect(reversibleResult(before, after, corrected), isNull);
    });

    test('is not offered once the board has other players, colors or leg', () {
      for (final change in <Game Function(Game)>[
        (g) => Game(
          id: g.id,
          white: g.black,
          black: g.white,
          board: g.board,
          outcome: g.outcome,
        ),
        (g) => Game(
          id: g.id,
          white: 'Cal',
          black: g.black,
          board: g.board,
          outcome: g.outcome,
        ),
        (g) => Game(
          id: g.id,
          white: g.white,
          black: g.black,
          board: g.board,
          leg: g.leg + 1,
          outcome: g.outcome,
        ),
      ]) {
        final current = _with(after, '1-1', change);
        expect(reversibleResult(before, after, current), isNull);
      }
    });
  });

  test('a corrected result says what it was; a first result does not', () {
    final won = _result(_event(), '1-1', Outcome.whiteWin);
    final first = summarizeStep(_event(), won);
    expect(first.title, contains('Ann – Ben'));
    expect(first.context, 'Open · Round 1 · Board 1');
    final corrected = summarizeStep(won, _result(won, '1-1', Outcome.draw));
    expect(
      corrected.context,
      'Open · Round 1 · Board 1 · was ${Outcome.whiteWin.label}',
    );
  });

  test('a correction that unpairs later rounds names the first of them', () {
    final won = _result(_event(rounds: 3), '1-1', Outcome.whiteWin);
    final step = summarizeStep(won, _result(won, '1-1', Outcome.draw, keep: 1));
    expect(step.context, endsWith('round 2 onward unpaired'));
  });

  test('a long list of names counts the ones it leaves out', () {
    final e = _event();
    final all = e.copy(sections: [e.sections.single.copy(players: _names)]);
    final said = describeChanges(e, all).join('; ');
    // Four joined: all named. Eight in a section: three, and five more.
    expect(said, contains('Eve; Fay; Gus; Hal'));
    final emptied = describeChanges(
      all,
      all.copy(sections: [all.sections.single.copy(players: const [])]),
    ).join('; ');
    expect(emptied, contains('Ann; Ben; Cal; and 5 more'));
  });
}
