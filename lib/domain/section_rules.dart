import 'fixed_schedule.dart';
import 'knockout.dart' show knockoutProblem;
import 'model.dart';
import 'scheveningen.dart' show scheveningenProblem;

/// How many rounds a round robin of [players] takes to finish: each plays
/// everyone once, or twice in a [doubleCycle].
int roundRobinRounds(int players, {bool doubleCycle = false}) =>
    (players.isOdd ? players : players - 1) * (doubleCycle ? 2 : 1);

/// Why a rating range cannot run from [floor] to [cap] (0 for none).
String? ratingBandProblem(int floor, int cap) => cap > 0 && floor >= cap
    ? 'The lowest rating must be under the cap of $cap.'
    : null;

/// Why [section] cannot stand as it is set up in [event], in the director's
/// words, with the setting at fault by its form key (empty for the section
/// as a whole); null when it can. The section forms and automation both
/// ask here before anything is saved.
({String field, String message})? sectionProblem(Event event, Section section) {
  final s = section;
  if (ratingBandProblem(s.ratingFloor, s.ratingCeiling) case final problem?) {
    return (field: 'ratingFloor', message: problem);
  }
  for (final (field, round) in [
    ('lastHalfByeRound', s.byeRules.lastHalfByeRound),
    ('irrevocableFromRound', s.byeRules.irrevocableFromRound),
  ]) {
    if (round > s.plannedRounds) {
      return (
        field: field,
        message:
            'Bye policy rounds cannot exceed the ${s.plannedRounds} planned rounds.',
      );
    }
  }
  if (s.fideRated && s.doubleGames && s.format == Format.swiss) {
    return (
      field: 'ratedBy',
      message:
          'FIDE Dutch pairings play one game per round. Choose one game per round, or rate this section by US Chess only.',
    );
  }
  if (s.fideRated &&
      s.accelerated != Acceleration.none &&
      s.accelerated != Acceleration.baku) {
    return (
      field: 'ratedBy',
      message:
          'US Chess accelerated pairings (28R) do not apply to a FIDE-rated section; its only acceleration is the Baku method. Set Accelerated pairings to Off first.',
    );
  }
  if (s.rrTable == crenshawTable &&
      s.format == Format.roundRobin &&
      s.players.length > crenshawMaxPlayers) {
    return (
      field: 'rrTable',
      message:
          'The Crenshaw-Berger tables cover 3 to $crenshawMaxPlayers players; this section has ${s.players.length}.',
    );
  }
  if (doubleCycleProblem(s) case final problem?) {
    return (field: 'doubleCycle', message: problem);
  }
  final format = switch (s.format) {
    Format.knockout => knockoutProblem(event, s),
    Format.scheveningen => scheveningenProblem(event, s),
    _ => null,
  };
  return format == null ? null : (field: '', message: format);
}
