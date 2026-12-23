part of 'tournament_controller_core.dart';

/// Section structure: creating and removing sections, separate entries, and
/// moving or swapping players between sections.
mixin _SectionCommands on _CommandContext, _RosterCommands {
  /// A side game or ladder entry keeps this person's identity but starts a
  /// separate score and history. Ordinary registration still rejects duplicates.
  Player addSectionEntry(String playerId, String sectionId) {
    final e = event!,
        original = e.player(playerId),
        target = _section(sectionId);
    final person = original.personId ?? original.id;
    if (target.players.any((id) => (e.player(id).personId ?? id) == person)) {
      throw const TournamentException(
        'This person already has an entry in that section.',
      );
    }
    if (target.rounds.isNotEmpty) {
      throw const TournamentException(
        'Add separate entries before the target section starts.',
      );
    }
    final entry = Player.fromJson({
      ...original.toJson(),
      'id': newId(),
      'personId': person,
      'byes': <String, int>{},
      'withdrawn': false,
    });
    change(
      'Enter ${original.name} separately in ${target.name}',
      e.copy(
        players: [...e.players, entry],
        sections: [
          for (final s in e.sections)
            s.id == target.id ? s.copy(players: [...s.players, entry.id]) : s,
        ],
      ),
    );
    return entry;
  }

  /// Adds one [format] section called [name] with [rounds] planned rounds.
  /// With [assignUnassigned], every player not yet in a section and not
  /// withdrawn joins it. Refused like [createSections].
  void addSection(
    String name,
    Format format,
    int rounds, {
    bool doubleGames = false,
    bool assignUnassigned = true,
  }) {
    final e = event!, title = checkNewSectionSettings(name, rounds, e.sections);
    final free = e.players
        .where((p) => !p.withdrawn && e.sectionOf(p.id) == null)
        .map((p) => p.id)
        .toList();
    change(
      'Create $title',
      e.copy(
        sections: [
          ...e.sections,
          Section(
            id: newId(),
            name: title,
            players: assignUnassigned ? free : [],
            format: format,
            plannedRounds: rounds,
            boardStart: nextBoard(e.sections),
            doubleGames: doubleGames,
            unrated: format == Format.bughouse,
          ),
        ],
      ),
    );
  }

  /// Puts exactly [players] into new sections before they play: one
  /// [format] section called [name], or for [Format.quad] groups of four by
  /// rating with any leftovers in a small Swiss. Players leave the unpaired
  /// sections they were in, and a section left empty by this is removed.
  /// With [unpair], pairings nobody has started in the sections they leave go
  /// in the same step. An empty [players] makes an empty section. [configure]
  /// sets the rest of each new section, given the event with all of them in
  /// it; what it refuses, by throwing, leaves the event as it was. Returns
  /// the new ids.
  List<String> createSections(
    List<String> players, {
    required Format format,
    String name = '',
    int rounds = 3,
    bool doubleGames = false,
    bool sideGames = false,
    int? boardStart,
    String timeControl = '',
    bool unpair = false,
    Section Function(Event event, Section section)? configure,
  }) {
    final pool = players.toSet();
    checkNewSectionPlayers(pool.toList(), unpair: unpair);
    var e = event!;
    if (unpair) {
      final paired = [
        for (final s in e.sections)
          if (s.rounds.isNotEmpty && s.players.any(pool.contains)) s,
      ];
      paired.forEach(_refuseBracketUnpair);
      e = _withoutUnplayed(e, {for (final s in paired) s.id}).event;
    }
    final emptied = sectionsEmptiedBy(e, pool);
    final kept = [
      for (final s in e.sections)
        if (!emptied.contains(s.id))
          s.players.any(pool.contains)
              // A manual quad schedule names roster slots, which shift.
              ? s.copy(
                  players: s.players.where((id) => !pool.contains(id)).toList(),
                  quadPairings: const [],
                )
              : s,
    ];
    var board = boardStart ?? nextBoard(kept);
    final entrants = [
      for (final p in e.players)
        if (pool.contains(p.id)) p,
    ];
    final created = <Section>[];
    String label;
    if (format == Format.quad) {
      final groups = planQuads(entrants, taken: kept.map((s) => s.name));
      for (final group in groups) {
        created.add(
          Section(
            id: newId(),
            name: group.name,
            players: [for (final p in group.players) p.id],
            format: group.format,
            boardStart: board,
            timeControl: timeControl,
          ),
        );
        board += (group.players.length + 1) ~/ 2;
      }
      label = 'Make ${created.length} sections';
    } else {
      final title = checkNewSectionSettings(name, rounds, kept);
      created.add(
        Section(
          id: newId(),
          name: title,
          players: [for (final p in entrants) p.id],
          format: format,
          plannedRounds: rounds,
          boardStart: board,
          doubleGames: doubleGames,
          sideGames: sideGames,
          timeControl: timeControl,
          unrated: format == Format.bughouse,
        ),
      );
      label = 'Create $title';
    }
    var next = e.copy(sections: [...kept, ...created]);
    if (configure != null) {
      final set = {for (final s in created) s.id: configure(next, s)};
      next = next.copy(
        sections: [for (final s in next.sections) set[s.id] ?? s],
      );
    }
    change(label, next);
    return [for (final s in created) s.id];
  }

  /// Refuses [players] for a new section as the section panel does: each
  /// listed once, none withdrawn, and none in a section that has been
  /// paired, or with [unpair] in one that has started. Automation's
  /// create_section shares these checks.
  void checkNewSectionPlayers(List<String> players, {bool unpair = false}) {
    final e = event!;
    if (players.toSet().length != players.length) {
      throw const TournamentException('A player is listed twice.');
    }
    for (final id in players) {
      final p = e.player(id), from = e.sectionOf(id);
      if (p.withdrawn) {
        throw TournamentException(
          '${p.name} has withdrawn. Reinstate them first.',
        );
      }
      if (from != null &&
          from.rounds.isNotEmpty &&
          !(unpair && notStarted(from))) {
        throw TournamentException(
          '${from.name} has ${unpair ? 'started' : 'been paired'}. Move ${p.name} from there instead.',
        );
      }
    }
  }

  /// Refuses a new section's [name] and [rounds] as the section panel
  /// does: a name no section in [sections] already has, and 1 to 32 rounds.
  /// Returns the name trimmed.
  String checkNewSectionSettings(
    String name,
    int rounds,
    Iterable<Section> sections,
  ) {
    final title = name.trim();
    if (title.isEmpty) {
      throw const TournamentException('Enter the section name.');
    }
    if (sections.any(
      (s) => s.name.trim().toLowerCase() == title.toLowerCase(),
    )) {
      throw TournamentException('There is already a section called $title.');
    }
    if (rounds < 1 || rounds > 32) {
      throw const TournamentException(
        'Number of rounds must be between 1 and 32.',
      );
    }
    return title;
  }

  /// Removing an unplayed section keeps its entrants in the event roster.
  void removeSection(String id) {
    final section = _section(id);
    if (section.rounds.isNotEmpty) {
      throw const TournamentException(
        'A section that has been paired cannot be deleted: its games are part of the record.',
      );
    }
    change(
      'Delete ${section.name}',
      event!.copy(sections: event!.sections.where((s) => s.id != id).toList()),
    );
  }

  /// Exchanges roster slots atomically; posted schedules cannot be rewritten.
  void swapPlayers(String first, String second, int expectedRevision) {
    final e = event!;
    if (e.revision != expectedRevision) {
      throw const TournamentException(
        'The event changed. Review the swap again.',
      );
    }
    e.player(first);
    e.player(second);
    final a = e.sectionOf(first), b = e.sectionOf(second);
    if (first == second || a == null || b == null || a.id == b.id) {
      throw const TournamentException(
        'Choose players in two different sections.',
      );
    }
    if (a.rounds.isNotEmpty || b.rounds.isNotEmpty) {
      throw const TournamentException(
        'Swap players before posting rounds. Existing pairings cannot be changed by a roster swap.',
      );
    }
    change(
      'Swap ${e.player(first).name} and ${e.player(second).name}',
      e.copy(
        sections: [
          for (final s in e.sections)
            s.copy(
              players: [
                for (final id in s.players)
                  id == first
                      ? second
                      : id == second
                      ? first
                      : id,
              ],
            ),
        ],
      ),
    );
  }

  /// The points a late entrant's bye for posted [round] of [section] scores
  /// when the director does not choose: half a point where the section's
  /// announced bye rules still allow a half-point bye for that round and
  /// the player has not used them up, otherwise zero.
  int lateEntryByePoints(Section section, Player player, int round) =>
      section.byeRules.halfByeProblem(player, round, declared: true) == null
      ? 1
      : 0;

  /// Enters players who are in no section into [sectionId] after it has
  /// been paired, even while its current round is being played. Each gets a
  /// bye recorded on every round already posted: [byes] (round → 0 or 1
  /// half-points) chooses them, and a round it leaves out takes
  /// [lateEntryByePoints]. The next round pairs them like anyone else. This
  /// is an entry, not a move between sections, so it needs no reason and
  /// records no transition.
  void enterLate(
    List<String> ids,
    String sectionId, {
    Map<int, int> byes = const {},
  }) {
    if (ids.isEmpty) return;
    final entered = _enteredLate(event!, ids, sectionId, byes);
    change(entered.action, entered.event);
  }

  /// Registers [player], who is new, and puts them in [sectionId], in one
  /// step that one Undo takes back. A section already paired takes them as
  /// [enterLate] does, with the missed-round byes of [lateByes]. When the
  /// section cannot take them nothing is saved.
  void addPlayer(
    Player player,
    String sectionId, {
    Map<int, int> lateByes = const {},
  }) {
    playerNotice = null;
    _refuseTakenId(event!, player);
    _checkAssignedRatings(event!, player);
    final target = _section(sectionId);
    final e = event!.copy(players: [...event!.players, player]);
    change(
      'Add ${player.name} to ${target.name}',
      target.rounds.isEmpty
          // An entry, as a late one is, and no move between sections.
          ? _movedInto(e, [
              player.id,
            ], sectionId)!.event.copy(transitions: e.transitions)
          : _enteredLate(e, [player.id], sectionId, lateByes).event,
    );
  }

  /// [e] with the players [ids] entered as [enterLate] says, not saved.
  ({String action, Event event}) _enteredLate(
    Event e,
    List<String> ids,
    String sectionId,
    Map<int, int> byes,
  ) {
    final target = _section(sectionId);
    final entering = ids.toSet();
    if (target.rounds.isEmpty) {
      throw TournamentException(
        '${target.name} has not been paired; add the players to it directly.',
      );
    }
    // A fixed schedule or bracket has no place for another player, and
    // turning the section into a Swiss would change the event announced.
    final format = pairingFormat(target);
    if (const [
      Format.quad,
      Format.roundRobin,
      Format.knockout,
      Format.scheveningen,
    ].contains(format)) {
      throw TournamentException(
        '${target.name} is a ${format == Format.quad ? 'quad' : format.label.toLowerCase()} that has started, and its schedule has no place for another player. Enter them in a Swiss section instead.',
      );
    }
    for (final MapEntry(key: round, value: points) in byes.entries) {
      if (round < 1 || round > target.rounds.length) {
        throw TournamentException(
          '${target.name} has posted ${target.rounds.length} ${target.rounds.length == 1 ? 'round' : 'rounds'}; a missed-round bye is for one of those.',
        );
      }
      if (points != 0 && points != 1) {
        throw const TournamentException(
          'A missed round scores zero or half a point.',
        );
      }
    }
    final people = {
      for (final id in target.players) e.player(id).personId ?? id: id,
    };
    final awards = <String, Map<int, int>>{};
    for (final id in entering) {
      final p = e.player(id), from = e.sectionOf(id);
      if (from != null) {
        throw TournamentException(
          '${p.name} is in ${from.name}. Move them from there instead.',
        );
      }
      if (p.withdrawn) {
        throw TournamentException(
          '${p.name} has withdrawn. Reinstate them first.',
        );
      }
      final person = p.personId ?? id;
      if (people[person] case final other?) {
        throw TournamentException(
          '${p.name} already has an entry in ${target.name} (${e.player(other).name}).',
        );
      }
      people[person] = id;
      // A ladder has no rounds to miss: batches of challenge games.
      if (target.format == Format.ladder) continue;
      final mine = <int, int>{};
      for (final r in target.rounds) {
        final chosen = byes[r.number];
        final entrant = p.copy(byes: {...p.byes, ...mine});
        if (chosen == 1) {
          final problem = target.byeRules.halfByeProblem(
            entrant,
            r.number,
            declared: true,
          );
          if (problem != null) throw TournamentException(problem);
        }
        mine[r.number] =
            chosen ?? lateEntryByePoints(target, entrant, r.number);
      }
      awards[id] = mine;
    }
    String describe(Map<int, int> mine) => [
      for (final MapEntry(key: round, value: points) in mine.entries)
        'round $round ${points == 1 ? '½' : '0'}',
    ].join(', ');
    final names = [for (final id in entering) e.player(id).name];
    // One list when every entrant has the same byes; otherwise each by name,
    // since the half-point bye limit can give one walk-up ½ and another 0.
    final described = {
      for (final MapEntry(key: id, value: mine) in awards.entries)
        if (mine.isNotEmpty) id: describe(mine),
    };
    final byeNote = described.isEmpty
        ? ''
        : described.values.toSet().length == 1 &&
              described.length == awards.length
        ? ' (byes: ${described.values.first})'
        : ' (byes: ${[for (final MapEntry(key: id, value: text) in described.entries) '${e.player(id).name} $text'].join('; ')})';
    final grown = target.copy(
      players: [...target.players, ...entering],
      rounds: [
        for (final r in target.rounds)
          r.copy(
            byes: [
              ...r.byes,
              for (final MapEntry(key: id, value: mine) in awards.entries)
                ByeAward(
                  id,
                  mine[r.number]!,
                  e.player(id).byes.containsKey(r.number)
                      ? lateRequestedBye
                      : lateEntryBye,
                ),
            ],
          ),
      ],
    );
    return (
      action:
          '${names.length == 1 ? 'Enter ${names.single}' : 'Enter ${names.length} players'} late in ${target.name}$byeNote',
      event: e.copy(
        // The byes stay on the player too, so a round posted again gives
        // the same bye and the half-point bye limit counts them.
        players: [
          for (final p in e.players)
            awards[p.id] == null
                ? p
                : p.copy(byes: {...p.byes, ...awards[p.id]!}),
        ],
        sections: keepBoardRanges(
          e.sections,
          [for (final s in e.sections) s.id == target.id ? grown : s],
          {target.id},
          out: e.withdrawnIds,
        ),
      ),
    );
  }

  /// Moves entries into [targetId]. Players who are in no section and join
  /// a section that has been paired are late entries ([enterLate], with the
  /// missed-round byes of [lateByes]); everything else is a move or a
  /// combination of sections, which after play started needs a [reason].
  /// Only the players who change section are moved and recorded in the
  /// transition.
  ///
  /// A round paired in a section involved and not started holds the move
  /// up, since its boards name the players as they were. With [unpair]
  /// those pairings go in the same step ([MoveCheck.unstarted]); a round
  /// with a result in is never touched.
  void movePlayers(
    List<String> ids,
    String targetId, {
    String reason = '',
    Map<int, int> lateByes = const {},
    bool unpair = false,
  }) {
    var from = event!;
    _section(targetId);
    if (unpair) {
      final known = {for (final p in from.players) p.id};
      final check = MoveCheck(from, ids.where(known.contains), targetId);
      if (check.problem case final problem?) throw TournamentException(problem);
      if (check.unstarted.isNotEmpty) {
        check.unstarted.forEach(_refuseBracketUnpair);
        from = _withoutUnplayed(from, {
          for (final s in check.unstarted) s.id,
        }).event;
      }
    }
    final target = from.sections.firstWhere((s) => s.id == targetId);
    final moving = {...ids}.where((id) => !target.players.contains(id));
    if (moving.isNotEmpty &&
        target.rounds.isNotEmpty &&
        moving.every(
          (id) =>
              from.players.any((p) => p.id == id) && from.sectionOf(id) == null,
        )) {
      enterLate(moving.toList(), targetId, byes: lateByes);
      return;
    }
    final moved = _movedInto(from, ids, targetId, reason: reason);
    if (moved != null) change(moved.action, moved.event);
  }

  /// Takes back the pairings of [sectionId]'s latest round, which nobody
  /// has started: the section stands as it did before Create pairings. The
  /// byes players asked for stay requested. Refused once a result is in.
  void unpairRound(String sectionId) {
    final s = _section(sectionId);
    change('Unpair round ${s.rounds.length} of ${s.name}', _latestUnpaired(s));
  }

  /// [unpairRound], and [playerId] gets a bye worth [points] in halves in
  /// that round, as [reserveBye] gives one, in the same step: the round
  /// paired again leaves them out.
  void unpairForBye(String playerId, int points) {
    final s = _sectionPlayedIn(playerId), round = s.rounds.length;
    final e = _latestUnpaired(s);
    final player = _withBye(s, e.player(playerId), round, points, null);
    change(
      'Unpair round $round of ${s.name}, ${points == 1 ? 'half-point' : 'zero-point'} bye for ${player.name}',
      e.copy(
        players: [for (final p in e.players) p.id == playerId ? player : p],
      ),
    );
  }

  /// [unpairRound], and the bye [playerId] asked for in that round is
  /// cancelled, as [cancelBye] cancels one, in the same step: the round
  /// paired again includes them.
  void unpairToPlay(String playerId) {
    final s = _sectionPlayedIn(playerId), round = s.rounds.length;
    final e = _latestUnpaired(s), player = e.player(playerId);
    if (!player.byes.containsKey(round)) {
      throw TournamentException(
        '${player.name} asked for no bye in round $round.',
      );
    }
    final playing = _withBye(s, player, round, null, null);
    change(
      'Unpair round $round of ${s.name}, no bye for ${player.name}',
      e.copy(
        players: [for (final p in e.players) p.id == playerId ? playing : p],
      ),
    );
  }

  /// [unpairRound], and [playerId], withdrawn when it was paired, is back in
  /// the same step: the round paired again includes them.
  void unpairAndReinstate(String playerId) {
    final s = _sectionPlayedIn(playerId);
    final e = _latestUnpaired(s);
    change(
      'Unpair round ${s.rounds.length} of ${s.name}, reinstate ${e.player(playerId).name}',
      e.copy(
        players: [
          for (final p in e.players)
            p.id == playerId ? p.copy(withdrawn: false) : p,
        ],
        sections: boardsForReinstated(e, {playerId}),
      ),
    );
  }

  Section _sectionPlayedIn(String playerId) =>
      event!.sectionOf(playerId) ??
      (throw TournamentException(
        '${event!.player(playerId).name} is in no section.',
      ));

  /// The event with the latest round of [s] taken back, or why it stays.
  Event _latestUnpaired(Section s) {
    if (s.rounds.isEmpty) {
      throw TournamentException('${s.name} has no round paired.');
    }
    final number = s.rounds.length;
    if (unplayedRounds(s) == 0) {
      throw TournamentException(
        'Round $number of ${s.name} has started, so its pairings stay. Correct its results, or go back in History.',
      );
    }
    _refuseBracketUnpair(s);
    return _withoutUnplayed(event!, {s.id}, most: 1).event;
  }

  /// A knockout's rounds are written into its bracket as they are paired.
  void _refuseBracketUnpair(Section s) {
    if (s.format != Format.knockout) return;
    throw TournamentException(
      'The round just paired in ${s.name} is part of its bracket. Use Undo or History to take it back.',
    );
  }

  /// [e] without the pairings nobody has played in the sections [ids]: all
  /// of each section's [unplayedRounds], or the latest [most] of them. A
  /// late entrant's bye in such a round was given only because the round was
  /// already posted, as in repairRound; it goes with the round, so the fresh
  /// pairing gives them a board.
  ({Event event, int discarded}) _withoutUnplayed(
    Event e,
    Set<String> ids, {
    int? most,
  }) {
    var discarded = 0;
    final lateByes = <String, Set<int>>{};
    Section trimmed(Section s) {
      final unplayed = unplayedRounds(s);
      final n = most != null && most < unplayed ? most : unplayed;
      if (n == 0) return s;
      discarded += n;
      for (final r in s.rounds.skip(s.rounds.length - n)) {
        for (final b in r.byes) {
          if (b.reason == lateEntryBye) {
            (lateByes[b.player] ??= {}).add(r.number);
          }
        }
      }
      final rounds = s.rounds.take(s.rounds.length - n).toList();
      // What round 1 fixed is free again once round 1 is gone.
      return rounds.isEmpty
          ? s.copy(rounds: rounds, bakuLast: '', fideOrder: const [])
          : s.copy(rounds: rounds);
    }

    final sections = [
      for (final s in e.sections) ids.contains(s.id) ? trimmed(s) : s,
    ];
    return (
      event: e.copy(
        players: [
          for (final p in e.players)
            lateByes[p.id] == null
                ? p
                : p.copy(
                    byes: {...p.byes}
                      ..removeWhere((r, _) => lateByes[p.id]!.contains(r)),
                  ),
        ],
        sections: sections,
      ),
      discarded: discarded,
    );
  }

  /// Combines the sections [sourceIds] into [targetId]: every player of
  /// each source moves over, in one step. The target keeps its name and
  /// settings.
  ///
  /// Pairings nobody has played yet do not stand in the way. Where the
  /// latest round of any section involved is paired but not started and has
  /// no result in ([unplayedRounds]), those pairings are discarded and the
  /// combined section is paired again with everyone in it, all in the same
  /// step. When that pairing cannot be made the sections are combined all
  /// the same, and `problem` says why. A source left with no rounds of its
  /// own goes with its players.
  ///
  /// Everything else is as [movePlayers]: the sections must then have
  /// played the same number of rounds, with every result in
  /// ([combineProblem]). The [reason] goes on record once rounds are played.
  Future<({bool paired, String? problem})> combineSections(
    Iterable<String> sourceIds,
    String targetId, {
    String reason = '',
  }) => whilePairing(() async {
    final (:action, event: combined, :discarded) = _combined(
      sourceIds,
      targetId,
      reason,
    );
    if (discarded == 0) {
      change(action, combined);
      return (paired: false, problem: null);
    }
    final revision = event!.revision;
    String? problem;
    try {
      final batch = await runProposal(combined, targetId, true);
      if (event?.revision == revision && batch.rounds.isNotEmpty) {
        change(action, _posted(combined, batch.rounds));
        secondaryBackup();
        return (paired: true, problem: null);
      }
      problem = batch.issues.values.join(' ');
    } catch (error) {
      problem = plainMessage(error);
    }
    if (event?.revision != revision) {
      throw const TournamentException(
        'The event changed while pairing. Combine the sections again.',
      );
    }
    change(action, combined);
    return (paired: false, problem: problem);
  });

  /// Why [combineSections] would refuse these sections as they stand; null
  /// when it would not.
  String? combineProblem(Iterable<String> sourceIds, String targetId) {
    try {
      _combined(sourceIds, targetId, '');
      return null;
    } on TournamentException catch (error) {
      return error.message;
    }
  }

  /// The event with [sourceIds] combined into [targetId], not saved, and how
  /// many rounds nobody had played were discarded for it.
  ({String action, Event event, int discarded}) _combined(
    Iterable<String> sourceIds,
    String targetId,
    String reason,
  ) {
    final e = event!;
    final target = _section(targetId);
    final ids = {...sourceIds};
    if (ids.isEmpty || ids.contains(targetId)) {
      throw const TournamentException('Choose a different section.');
    }
    for (final id in ids) {
      _section(id);
    }
    // In the order of the tabs, whatever order they were chosen in.
    final sources = [
      for (final s in e.sections)
        if (ids.contains(s.id)) s,
    ];
    final (event: cleared, :discarded) = _withoutUnplayed(e, {
      ...ids,
      targetId,
    });
    // One has begun the round that another only has paired: that round is to
    // be finished, not discarded on one side.
    final involved = [
      for (final s in e.sections)
        if (s.id == targetId || ids.contains(s.id)) s,
    ];
    final number = target.rounds.length;
    if (discarded > 0 &&
        involved.any((s) => unplayedRounds(s) == 0) &&
        involved.every((s) => s.rounds.length == number)) {
      final waiting = [
        for (final s in involved)
          if (!s.rounds.last.complete) s.name,
      ];
      throw TournamentException(
        'Round $number has begun. Enter its results in ${nameList(waiting)} '
        'first.',
      );
    }
    final emptied = {
      for (final s in cleared.sections)
        if (ids.contains(s.id) && s.rounds.isEmpty) s.id,
    };
    final moved = _movedInto(
      cleared,
      [for (final s in sources) ...s.players],
      targetId,
      reason: reason.trim().isEmpty ? 'Combined sections' : reason,
      dropSections: emptied,
    );
    return (
      action:
          'Combine ${nameList([for (final s in sources) s.name])} '
          'into ${target.name}',
      event: moved?.event ?? cleared,
      discarded: discarded,
    );
  }

  /// [e] with the players [ids] moved into [targetId], not saved; null when
  /// nobody changes section. [e] is the event as it stands, or with unplayed
  /// pairings already cleared by [movePlayers] or [combineSections].
  /// [dropSections] are removed as well, and then it is never null.
  ({String action, Event event})? _movedInto(
    Event e,
    List<String> ids,
    String targetId, {
    String reason = '',
    Set<String> dropSections = const {},
  }) {
    final target = e.sections.firstWhere((s) => s.id == targetId);
    final unknown = ids.where((id) => !e.players.any((p) => p.id == id));
    if (unknown.isNotEmpty) {
      throw const TournamentException('A selected player no longer exists.');
    }
    // Players already in the target stay where they are; when nobody
    // changes section, nothing is saved or recorded.
    final moving = [
      for (final id in {...ids})
        if (!target.players.contains(id)) id,
    ];
    if (moving.isEmpty && dropSections.isEmpty) return null;
    final sources = e.sections
        .where((s) => s.id != targetId && s.players.any(moving.contains))
        .toList();
    // Bughouse partners are fixed once round 1 is posted; before that a
    // move leaves the partner unpartnered, as setPartners describes.
    for (final s in sources.where((s) => s.rounds.isNotEmpty)) {
      for (final pair in s.partners) {
        if (pair.any(moving.contains)) {
          throw TournamentException(
            '${e.player(pair[0]).name} and ${e.player(pair[1]).name} are partners in ${s.name}, and partnerships are fixed once round 1 is posted.',
          );
        }
      }
    }
    // A round-robin schedule is derived from its full roster, so removing only
    // some players after play would silently re-pair earlier opponents.
    for (final s in sources) {
      if (hasFixedSchedule(s) &&
          s.rounds.isNotEmpty &&
          !s.players.every(moving.contains)) {
        throw TournamentException(
          '${s.name} is a ${s.format == Format.quad ? 'quad' : 'round robin'} with games played. Move all of its players together, or none.',
        );
      }
    }
    final affected = {...sources, target};
    final check = MoveCheck(e, moving, targetId);
    if ([?check.problem, ?check.pairedProblem] case final problems
        when problems.isNotEmpty) {
      throw TournamentException(problems.join(' '));
    }
    if (affected.any((s) => s.rounds.isNotEmpty) && reason.trim().isEmpty) {
      throw const TournamentException(
        'Say why the players are moving. Games already played stay with the section they were played in, on the wall chart and in the rating report.',
      );
    }
    // Side-game entries and re-entries are the same person as another entry;
    // a section holds at most one entry per person.
    final people = <String, String>{
      for (final id in target.players)
        if (!moving.contains(id)) e.player(id).personId ?? id: id,
    };
    for (final id in moving) {
      final p = e.player(id), person = p.personId ?? id;
      if (people[person] case final other? when other != id) {
        throw TournamentException(
          '${p.name} already has an entry in ${target.name} (${e.player(other).name}).',
        );
      }
      people[person] = id;
    }
    final members = {...target.players, ...moving}.toList();
    // Before any play a move is only a roster edit; afterwards the merged
    // section's schedule no longer holds, so it continues as a Swiss.
    final played = affected.any((s) => s.rounds.isNotEmpty);
    // Partners moved together into a bughouse section stay partners; one
    // moved alone leaves the other unpartnered, as setPartners describes.
    final carried = target.format == Format.bughouse
        ? [
            for (final s in sources)
              for (final pair in s.partners)
                if (pair.every(moving.contains)) pair,
          ]
        : const <List<String>>[];
    final changed = <String>{};
    final sections = e.sections.map((s) {
      final players = s.id == targetId
          ? members
          : s.players.where((id) => !moving.contains(id)).toList();
      if (listEquals(players, s.players)) {
        return s.id == targetId && played ? s.copy(format: Format.swiss) : s;
      }
      changed.add(s.id);
      return s.copy(
        players: players,
        partners: [
          for (final pair in s.partners)
            if (pair.every(players.contains)) pair,
          if (s.id == targetId) ...carried,
        ],
        format: s.id == targetId && played ? Format.swiss : null,
        // A manual quad schedule names roster slots, which shift.
        quadPairings: const [],
      );
    }).toList();
    final allocated = keepBoardRanges(
      e.sections,
      sections,
      changed,
      out: e.withdrawnIds,
    );
    return (
      action: moving.length == 1
          ? 'Move ${e.player(moving.single).name} to ${target.name}'
          : 'Move ${moving.length} players to ${target.name}',
      event: e.copy(
        sections: [
          for (final s in allocated)
            if (!dropSections.contains(s.id)) s,
        ],
        transitions: [
          ...e.transitions,
          if (moving.isNotEmpty)
            {
              'players': moving,
              'target': targetId,
              'effectiveRound': target.rounds.length + 1,
              'reason': reason,
              'revision': e.revision,
            },
        ],
      ),
    );
  }
}
