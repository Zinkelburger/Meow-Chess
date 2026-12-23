import '../domain/model.dart';

/// A rating as typed and shown: UNR for unrated.
String ratingText(int rating) => rating == 0 ? 'UNR' : '$rating';

/// Reads a typed rating. Blank, UNR and "unrated" mean unrated (0).
int? parseRating(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty || t == 'unr' || t == 'unr.' || t == 'unrated') return 0;
  final n = int.tryParse(t);
  return n == null || n < 0 ? null : n;
}

/// ½-point units as a short label: 0, ½, 1, 1½ …
String halves(int n) => n == 1
    ? '½'
    : n.isOdd
    ? '${n ~/ 2}½'
    : '${n ~/ 2}';

/// First and last board a section uses without the players in [out], who
/// have withdrawn, e.g. "boards 3 to 4".
String boardRange(Section s, {Set<String> out = const {}}) =>
    boardsText(s.boardStart, s.boardStart + boardsNeeded(s, out: out) - 1);

/// "board 3", "boards 3 to 4".
String boardsText(int first, int last) =>
    last <= first ? 'board $first' : 'boards $first to $last';
