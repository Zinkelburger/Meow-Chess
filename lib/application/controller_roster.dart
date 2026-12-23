part of 'tournament_controller_core.dart';

/// Player entries: registration and edits, teams, do-not-pair requests,
/// byes, withdrawals and removals.
mixin _RosterCommands on _CommandContext {
  /// Rule 28H: after [savePlayer], advice the TD should see (the player now
  /// exceeds their section's rating ceiling). Cleared by the next save.
  String? playerNotice;

  /// Refuses [player] when another person in [e] already has their ID.
  void _refuseTakenId(Event e, Player player) {
    if (!isMemberId(player.memberId)) return;
    final duplicate = e.players
        .where(
          (p) =>
              p.id != player.id &&
              (p.personId ?? p.id) != (player.personId ?? player.id) &&
              p.memberId == player.memberId &&
              // Rule 28S: a re-entry is the same member as the entry it
              // replaced.
              !sameReentryChain(e, p, player),
        )
        .firstOrNull;
    if (duplicate == null) return;
    final section = e.sectionOf(duplicate.id);
    throw TournamentException(
      'The US Chess ID ${player.memberId} belongs to ${duplicate.name}, who is already in ${section?.name ?? 'this event'}. Check the ID.',
    );
  }

  /// Registers new entries as one step, each held to the rules
  /// [savePlayer] holds one to: an ID nobody else has, and an assigned
  /// rating that says why.
  void registerPlayers(List<Player> additions, {String? action}) {
    if (additions.isEmpty) {
      throw const TournamentException('Provide at least one player.');
    }
    var e = event!;
    for (final player in additions) {
      final next = e.copy(players: [...e.players, player]);
      _refuseTakenId(next, player);
      _checkAssignedRatings(next, player);
      e = next;
    }
    change(
      action ??
          (additions.length == 1
              ? 'Register ${additions.single.name}'
              : 'Register ${additions.length} players'),
      e,
    );
  }

  void savePlayer(Player player) {
    final e = event!;
    playerNotice = null;
    _refuseTakenId(e, player);
    final previous = e.players.where((p) => p.id == player.id).firstOrNull;
    if (previous != null &&
        (previous.rating != player.rating ||
            previous.memberId != player.memberId) &&
        // By value: the evidence holds the rating not in use as a nested
        // record, which a reload rebuilds.
        deepEquals(previous.ratingEvidence, player.ratingEvidence)) {
      player = player.copy(
        ratingEvidence: {
          'kind': 'TD-assigned',
          if (previous.memberId == player.memberId &&
              previous.ratingEvidence['registrationRating'] != null)
            'registrationRating': previous.ratingEvidence['registrationRating'],
          // The supplement stays on file for the same ID: a typed rating is
          // the entered one, and the director can still switch back.
          if (previous.memberId == player.memberId)
            'supplement': ?supplementOnFile(previous),
        },
      );
    }
    if (previous != null &&
        fideRatingsLocked(e, previous) &&
        (previous.fideStandard != player.fideStandard ||
            previous.fideRapid != player.fideRapid ||
            previous.fideBlitz != player.fideBlitz)) {
      throw TournamentException(
        '${previous.name}\'s FIDE ratings stay as they were when round 1 was paired; the FIDE-rated section is ranked and reported with them.',
      );
    }
    if (previous == null ||
        previous.pairingRating != player.pairingRating ||
        previous.prizeRating != player.prizeRating ||
        previous.rating != player.rating) {
      _checkAssignedRatings(e, player);
    }
    final exists = e.players.any((p) => p.id == player.id);
    change(
      exists ? 'Edit ${player.name}' : 'Register ${player.name}',
      e.copy(
        players: exists
            ? e.players.map((p) => p.id == player.id ? player : p).toList()
            : [...e.players, player],
        sections: (previous?.withdrawn ?? false) && !player.withdrawn
            ? boardsForReinstated(e, {player.id})
            : null,
      ),
    );
    // Rule 28H: a revised rating can make the player ineligible for the
    // section. The save stands; the TD decides what to do.
    final section = e.sectionOf(player.id);
    if (previous != null &&
        section != null &&
        previous.effectivePairingRating != player.effectivePairingRating) {
      if (eligibilityProblem(event!, player, section) case final problem?) {
        // Rule 28H is about a section's announced range; a play-up limit is
        // the event's own rule, so only the range is cited.
        final rangeRule = ratingRangeProblem(player, section) != null;
        playerNotice =
            '$problem${rangeRule ? ' (rule 28H)' : ''} '
            'Move the player to an appropriate section, with half-point byes for rounds missed${rangeRule ? ' (28H2)' : ''}, or remove them${rangeRule ? ' (28H1)' : ''}.';
      }
    }
  }

  /// K03: lets [playerId] play in their section although their rating is
  /// outside its range, recording [reason]. An empty [reason] takes the
  /// exception back, so the player is flagged again.
  void allowOutsideRange(String playerId, String reason) {
    final e = event!, p = e.player(playerId), s = e.sectionOf(playerId);
    if (s == null) {
      throw const TournamentException('Put the player in a section first.');
    }
    final why = reason.trim();
    if (why.isNotEmpty &&
        eligibilityProblem(e, p, s.copy(rangeExceptions: const {})) == null) {
      throw TournamentException(
        '${p.name} is within the ${s.name} rating range already.',
      );
    }
    change(
      why.isEmpty
          ? 'Flag ${p.name} outside the ${s.name} rating range'
          : 'Allow ${p.name} in ${s.name}',
      e.copy(
        sections: [
          for (final x in e.sections)
            x.id == s.id
                ? x.copy(
                    rangeExceptions: {
                      for (final MapEntry(:key, :value)
                          in x.rangeExceptions.entries)
                        if (key != playerId) key: value,
                      if (why.isNotEmpty) playerId: why,
                    },
                  )
                : x,
        ],
      ),
    );
  }

  /// Team membership is a roster label; it does not imply a pairing restriction.
  void assignTeam(Iterable<String> ids, String team) {
    final e = event!, selected = ids.toSet();
    for (final id in selected) {
      e.player(id);
    }
    change(
      'Assign team to ${selected.length} players',
      e.copy(
        players: [
          for (final p in e.players)
            selected.contains(p.id) ? p.copy(team: team.trim()) : p,
        ],
      ),
    );
  }

  void avoidPair(String a, String b, bool avoid) {
    final e = event!;
    if (a == b) {
      throw const TournamentException('Choose two different players.');
    }
    e.player(a);
    e.player(b);
    change(
      '${avoid ? 'Add' : 'Remove'} do-not-pair request',
      e.copy(
        players: [
          for (final p in e.players)
            if (p.id == a || p.id == b)
              p.copy(
                avoid: avoid
                    ? {...p.avoid, p.id == a ? b : a}
                    : p.avoid.difference({p.id == a ? b : a}),
              )
            else
              p,
        ],
      ),
    );
  }

  /// Marks [playerId]'s registration note as dealt with, or with [handled]
  /// false as waiting again.
  void markNoteHandled(String playerId, {bool handled = true}) {
    final e = event!, p = e.player(playerId);
    if (p.registrationNote.trim().isEmpty || p.noteWaiting != handled) return;
    change(
      handled
          ? 'Deal with ${p.name}’s registration note'
          : 'Reopen ${p.name}’s registration note',
      e.copy(
        players: [
          for (final x in e.players)
            x.id == playerId
                ? x.copy(noteHandled: handled ? x.registrationNote : '')
                : x,
        ],
      ),
    );
  }

  /// Adds new entries and returns how many rows were skipped as existing.
  /// A member ID is identity; a name only identifies someone when either side
  /// lacks an ID, so two members who share a name are both admitted.
  ///
  /// [sections] (player ID → section label, from the registration list)
  /// places the new entries as [planSections] describes, in the same undo
  /// step; a label no section matches starts a Swiss section whose rounds
  /// the director sets afterwards ([Section.roundsUnset]).
  int importPlayers(
    List<Player> players, {
    Map<String, String> sections = const {},
  }) {
    final e = event!;
    final additions = newEntries(e.players, players);
    if (additions.isEmpty) {
      throw const TournamentException(
        'No new entries. Existing names and IDs are preserved.',
      );
    }
    final added = e.copy(players: [...e.players, ...additions]);
    final plan = planSections(e, {
      for (final p in additions) p.id: ?sections[p.id],
    });
    change(
      'Import ${additions.length} players',
      applySectionPlan(added, plan, newId: newId),
    );
    return players.length - additions.length;
  }

  /// Reserves or changes a future bye worth [points]: 0, 1 or 2 for a zero,
  /// half or full point, as the file stores them. Rules 22C1–22C4 limit
  /// half-point byes by the section's [ByePolicy]; zero-point byes are always
  /// allowed. [irrevocable] true declares the bye irrevocable (22C4), false
  /// withdraws the declaration, null keeps it. [cancelBye] removes a bye.
  ///
  /// For a round already posted in which the player has no game (a late
  /// entrant's missed round), [points] 0 or 1 sets that round's bye to
  /// zero or half a point; see [_setMissedRoundBye].
  void reserveBye(String playerId, int round, int points, {bool? irrevocable}) {
    if (points < 0 || points > 2) {
      throw const TournamentException(
        'A bye is worth zero, half or one point.',
      );
    }
    _setBye(playerId, round, points, irrevocable);
  }

  /// Cancels the bye [playerId] reserved for [round]; cancelling a bye that
  /// is not there changes nothing. [irrevocable] is as for [reserveBye]:
  /// kept, a cancelled irrevocable bye still counts under 22C5.
  void cancelBye(String playerId, int round, {bool? irrevocable}) =>
      _setBye(playerId, round, null, irrevocable);

  /// The one bye edit behind [reserveBye] and [cancelBye]: [points] null
  /// removes the bye for [round].
  void _setBye(String playerId, int round, int? points, bool? irrevocable) {
    if (round < 1) {
      throw const TournamentException('Choose a round from 1 on.');
    }
    final e = event!;
    final s = e.sectionOf(playerId);
    if (s != null && round <= s.rounds.length) {
      if (points == null) {
        throw TournamentException(
          'Round $round is posted. A missed round\'s bye can be set to zero or half a point, but not cancelled.',
        );
      }
      _setMissedRoundBye(s, playerId, round, points);
      return;
    }
    savePlayer(_withBye(s, e.player(playerId), round, points, irrevocable));
  }

  /// The bye of a player who sat out posted [round] of [s] (a late entrant,
  /// a requested bye, a player who joined from another section): zero or
  /// half a point, changed in the round itself so standings, wall charts
  /// and the rating report follow. A round the player played, and a bye the
  /// pairing allocated, stay as they are.
  void _setMissedRoundBye(Section s, String playerId, int round, int points) {
    final e = event!, player = e.player(playerId);
    final posted = s.rounds[round - 1];
    if (posted.games.any((g) => g.white == playerId || g.black == playerId)) {
      throw TournamentException(
        'Round $round is posted and ${player.name} has a game in it. Correct that game\'s result instead.',
      );
    }
    final old = posted.byes.where((b) => b.player == playerId).firstOrNull;
    if (old != null && old.allocated) {
      throw TournamentException(
        '${player.name}\'s round $round bye was given by the pairing and stays a full point.',
      );
    }
    if (points < 0 || points > 1) {
      throw const TournamentException(
        'A missed round scores zero or half a point.',
      );
    }
    if (points == 1) {
      final problem = s.byeRules.halfByeProblem(player, round, declared: true);
      if (problem != null) throw TournamentException(problem);
    }
    final bye = ByeAward(
      playerId,
      points,
      old == null || old.reason == 'Withdrawn' ? 'Missed round' : old.reason,
    );
    change(
      '${player.name}: ${points == 1 ? 'half-point' : 'zero-point'} bye for round $round',
      e.copy(
        players: [
          for (final p in e.players)
            p.id == playerId ? p.copy(byes: {...p.byes, round: points}) : p,
        ],
        sections: [
          for (final x in e.sections)
            x.id == s.id
                ? x.copy(
                    rounds: [
                      for (final r in x.rounds)
                        r.number == round
                            ? r.copy(
                                byes: [
                                  for (final b in r.byes)
                                    if (b.player != playerId) b,
                                  bye,
                                ],
                              )
                            : r,
                    ],
                  )
                : x,
        ],
      ),
    );
  }

  /// Withdraws or reinstates several players as one undoable change.
  void setWithdrawn(Iterable<String> ids, bool withdrawn) {
    final e = event!, chosen = ids.toSet();
    for (final id in chosen) {
      e.player(id);
    }
    final verb = withdrawn ? 'Withdraw' : 'Reinstate';
    change(
      chosen.length == 1
          ? '$verb ${e.player(chosen.single).name}'
          : '$verb ${chosen.length} players',
      e.copy(
        players: [
          for (final p in e.players)
            chosen.contains(p.id) ? p.copy(withdrawn: withdrawn) : p,
        ],
        sections: withdrawn ? null : boardsForReinstated(e, chosen),
      ),
    );
  }

  /// Sets [playerId] aside as a second entry for [realId], who is one person
  /// entered twice. An entry no round names is removed. One that has been
  /// paired stays, withdrawn and without a US Chess ID, so the forfeits it
  /// gave stand and the rating report leaves it out.
  void markDuplicate(String playerId, String realId) {
    final e = event!, spare = e.player(playerId), real = e.player(realId);
    if (playerId == realId) {
      throw const TournamentException('Choose the entry that is to stay.');
    }
    if (removeBlocker(e, playerId) == null) {
      removePlayers([playerId]);
      return;
    }
    if (duplicateBlocker(e, playerId) case final problem?) {
      throw TournamentException(problem);
    }
    final note = [
      '$duplicateNote ${real.name}.',
      if (spare.memberId.isNotEmpty) 'Entered with ID ${spare.memberId}.',
    ].join(' ');
    change(
      'Mark ${spare.name} as a duplicate of ${real.name}',
      e.copy(
        players: [
          for (final p in e.players)
            p.id == playerId
                ? p.copy(
                    withdrawn: true,
                    memberId: '',
                    notes: [
                      if (p.notes.trim().isNotEmpty) p.notes.trim(),
                      note,
                    ].join('\n'),
                  )
                : p,
        ],
      ),
    );
  }

  /// Takes entries that never played out of the event entirely, along with
  /// every reference to them. Played entries are withdrawn instead.
  void removePlayers(Iterable<String> ids) {
    final e = event!, gone = ids.toSet();
    if (gone.isEmpty) return;
    for (final id in gone) {
      if (removeBlocker(e, id) case final problem?) {
        throw TournamentException(problem);
      }
    }
    final touched = {
      for (final s in e.sections)
        if (s.players.any(gone.contains)) s.id,
    };
    change(
      gone.length == 1
          ? 'Remove ${e.player(gone.single).name}'
          : 'Remove ${gone.length} players',
      e.copy(
        players: [
          for (final p in e.players)
            if (!gone.contains(p.id))
              p.avoid.any(gone.contains)
                  ? p.copy(avoid: p.avoid.difference(gone))
                  : p,
        ],
        sections: [
          for (final s in e.sections)
            touched.contains(s.id)
                // A manual quad schedule names roster slots, which shift.
                ? s.copy(
                    players: s.players
                        .where((id) => !gone.contains(id))
                        .toList(),
                    // A removed player's bughouse partner is left unpartnered.
                    partners: [
                      for (final pair in s.partners)
                        if (!pair.any(gone.contains)) pair,
                    ],
                    quadPairings: const [],
                  )
                : s,
        ],
        // Only pre-play moves can name them; drop them from those records.
        transitions: [
          for (final t in e.transitions)
            if (!(t['players'] as List).any(gone.contains))
              t
            else if ((t['players'] as List).any((id) => !gone.contains(id)))
              {
                ...t,
                'players': [
                  for (final id in t['players'] as List)
                    if (!gone.contains(id)) id,
                ],
              },
        ],
      ),
    );
  }
}

/// [player] of [s] with the bye for the unpaired [round] set as
/// [_RosterCommands._setBye] says; throws when the section's rules refuse it.
Player _withBye(
  Section? s,
  Player player,
  int round,
  int? points,
  bool? irrevocable,
) {
  final byes = {...player.byes};
  final declared = {...player.irrevocableByes};
  if (irrevocable == true) declared.add(round);
  if (irrevocable == false) declared.remove(round);
  if (points == null) {
    byes.remove(round);
  } else {
    if (points == 1 && s != null) {
      final problem = s.byeRules.halfByeProblem(
        player,
        round,
        declared: declared.contains(round),
      );
      if (problem != null) throw TournamentException(problem);
    }
    byes[round] = points;
  }
  return player.copy(byes: byes, irrevocableByes: declared);
}
