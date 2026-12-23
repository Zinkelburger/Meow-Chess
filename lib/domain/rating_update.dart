import 'fixed_schedule.dart';
import 'member_observation.dart';
import 'model.dart';
import 'rating_choice.dart';
import 'rating_system.dart';

/// Whether [p]'s rating is fixed for pairing: their section is paired, and
/// they are in it as they were rated then. Someone with no game in any posted
/// round, as a late entry whose rating was mistyped, can still be put right:
/// nothing was paired from it, and posting round 1 fixed the pairing numbers
/// by place on the list (28B), so no number moves. Schedules and brackets
/// drawn from the ratings, and FIDE's ranking, stay fixed for everyone.
bool pairingRatingFixed(Event e, Player p) {
  final s = e.sectionOf(p.id);
  if (s == null || s.rounds.isEmpty) return false;
  return s.fideRated ||
      pairingFormat(s) != Format.swiss ||
      e.games.any((g) => g.white == p.id || g.black == p.id);
}

/// Explains why an observed rating cannot replace the reviewed local value.
/// Unrelated edits do not invalidate a review; identity, rating and pairings do.
String? ratingUpdateProblem({
  required Event current,
  required Event snapshot,
  required Player player,
  required MemberObservation observation,
  required String category,
}) {
  if (current.id != snapshot.id) return 'Event changed. Refresh again.';
  final original = snapshot.players.where((p) => p.id == player.id).firstOrNull;
  if (original == null) {
    return 'Added after this refresh. Refresh again to include.';
  }
  if (original.memberId != player.memberId ||
      original.rating != player.rating) {
    return 'Edited since lookup. Refresh again to review this player.';
  }
  if (observation.id != player.memberId) {
    return 'The returned member does not match the requested ID.';
  }
  final system = RatingSystem.parse(category);
  if (system == null) return 'Choose a recognized rating system.';
  final rating = observation.ratings[system.code];
  if (rating == null || rating <= 0 || rating > 4000) {
    return 'No ${system.label} rating. Current rating kept.';
  }
  if (observation.supplementDate == null) {
    return 'No dated supplement. Retry later.';
  }
  if (pairingRatingFixed(current, player)) {
    return 'Section already paired. Pairing rating kept.';
  }
  if (observation.alreadyApplied(player, category)) {
    return 'Already up to date.';
  }
  return null;
}

/// Applies approved evidence without discarding a more recent membership check.
Player applyRatingObservation(
  Player player,
  MemberObservation observation,
  String category,
) {
  final system = RatingSystem.parse(category);
  if (system == null) {
    throw const TournamentException('Choose a recognized rating system.');
  }
  final previous = DateTime.tryParse(
    '${player.membershipEvidence['retrievedAt']}',
  );
  final retrieved = DateTime.tryParse(observation.retrievedAt);
  return player.copy(
    rating: observation.ratings[system.code],
    // The rating this replaces stays on file, so the director can switch
    // back to it.
    ratingEvidence: supplementEvidence(player, observation.toJson(), system),
    membershipEvidence:
        previous != null && (retrieved == null || previous.isAfter(retrieved))
        ? player.membershipEvidence
        : observation.toJson(),
  );
}
