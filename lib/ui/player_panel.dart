import '../application/member_lookup.dart';
import 'pane_controls.dart';
import 'rating_settings.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../application/diagnostics.dart';
import '../application/failures.dart';
import '../application/tournament_controller.dart';
import '../domain/model.dart';
import '../domain/membership.dart';
import '../domain/name_match.dart' show nearlySameName;
import 'membership_style.dart';
import '../domain/eligibility.dart';
import '../domain/fide.dart';
import '../domain/us_chess.dart';
import 'drafts.dart';
import 'theme.dart';
import '../infrastructure/member_directory.dart';
import 'member_identity_lookup.dart';
import '../domain/member_observation.dart';
import '../domain/rating_choice.dart';
import '../domain/rating_update.dart' show pairingRatingFixed;

import 'pairing_reasons.dart';
import 'panels.dart' show HeldOpenNote, SavesOnLeave;
import 'player_actions.dart';
import 'fide_list_panel.dart';
import 'fide_mode.dart';
import 'side_panel.dart';
import 'player_format.dart';
import 'rating_refresh.dart';
import 'rating_review_panel.dart';
import 'select.dart';
import 'workspace_status.dart' show showNotice, showUndoNotice;
import '../domain/pairing.dart';
import '../domain/round_facts.dart';
import 'players_view_model.dart' show playerGames;
import 'result_format.dart' show pointsText;

class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    required this.controller,
    required this.onClose,
    this.player,
    this.sectionId,
    this.memberLookup = fetchMember,
    this.identityLookup = fetchMembership,
    this.memberSearch = searchMembers,
    this.focusField,
    this.ratingReview,
    this.onBackToReview,
    this.onRemoved,
    super.key,
  });
  final TournamentController controller;

  /// Confirms a removal with Undo; the card closes either way, since the
  /// player is gone.
  final ActionDone? onRemoved;
  final String? focusField;

  /// An open US Chess rating review. The player stays fully editable; this
  /// player's proposal shows under the Rating field.
  final RatingRefresh? ratingReview;
  final VoidCallback? onBackToReview;

  /// Where a new player goes by default: the section on screen.
  final String? sectionId;

  /// Null to add a new player.
  final Player? player;
  final MemberLookup memberLookup;
  final MemberLookup identityLookup;
  final Future<List<MemberObservation>> Function(String) memberSearch;
  final VoidCallback onClose;
  @override
  State<PlayerPanel> createState() => PlayerPanelState();
}

class PlayerPanelState extends State<PlayerPanel> with SavesOnLeave {
  static const _fields = [
    ('name', 'Full name', 1),
    ('memberId', 'US Chess ID', 1),
    ('rating', 'Rating', 1),
    ('state', 'State (2 letters)', 1),
    ('memberExpires', 'Membership expires (YYYY-MM-DD)', 1),
    ('reportName', 'Name on rating report', 1),
    ('team', 'Team', 1),
    ('notes', 'Notes', 3),
    // Rules 28E/28F, 28C2/28D1: TD-assigned and disclosed foreign ratings.
    ('pairingRating', 'Pairing rating (blank = published)', 1),
    ('prizeRating', 'Prize rating (blank = published)', 1),
    ('ratingNote', 'Cause for the assigned rating', 2),
    ('foreignRating', 'Foreign or FIDE rating', 1),
    ('foreignFederation', 'Federation', 1),
    // Rule 20M3 / 35: a board this player always sits at.
    ('fixedBoard', 'Fixed board number (blank = none)', 1),
    ('fideId', 'FIDE ID', 1),
    ('fideStandard', 'Standard', 1),
    ('fideRapid', 'Rapid', 1),
    ('fideBlitz', 'Blitz', 1),
    ('title', 'FIDE title', 1),
    ('federation', 'Federation', 1),
    ('birthDate', 'Birth date', 1),
    ('sex', 'Sex', 1),
  ];
  final text = {for (final f in _fields) f.$1: TextEditingController()};
  final fieldFocus = {for (final f in _fields) f.$1: FocusNode()};

  /// Collapsible groups below the identity fields. Adding a player keeps
  /// the extras under one "More details" group so a walk-up stays quick.
  static const _groups = [
    'pairing',
    'missed',
    'games',
    'byes',
    'uschess',
    'fide',
    'assigned',
    'requests',
    'team',
    'notes',
    'more',
  ];
  final groupFocus = {for (final g in _groups) g: FocusNode()};

  /// Groups open in this panel. A TD's own open/close choice is remembered
  /// across players; otherwise a group opens where it is likely needed.
  final expanded = <String>{};

  String? groupOf(String field) => widget.player == null
      ? switch (field) {
          'state' ||
          'memberExpires' ||
          'reportName' ||
          'team' ||
          'notes' ||
          'fideId' => 'more',
          _ => null,
        }
      : switch (field) {
          'memberExpires' || 'reportName' => 'uschess',
          'team' => 'team',
          'notes' => 'notes',
          'byes' => 'byes',
          'avoid' || 'fixedBoard' => 'requests',
          'fideId' ||
          'fideStandard' ||
          'fideRapid' ||
          'fideBlitz' ||
          'title' ||
          'federation' ||
          'birthDate' ||
          'sex' => 'fide',
          'pairingRating' ||
          'prizeRating' ||
          'ratingNote' ||
          'foreignRating' ||
          'foreignFederation' => 'assigned',
          _ => null,
        };

  String _groupPref(String group) => 'player-panel-group-$group';

  void openGroups() {
    expanded.clear();
    final e = c.event!, p = widget.player;
    final s = p == null ? null : e.sectionOf(p.id);
    bool byDefault(String group) => switch (group) {
      'byes' => s == null || s.format == Format.swiss,
      // Rounds missed are there to be seen: closed, they would hide a score.
      'missed' => true,
      'uschess' =>
        p != null &&
            MembershipSummary(p, eventDate: e.lastDate).severity !=
                MembershipSeverity.normal,
      // A FIDE-rated section needs the ID: show where it goes.
      'fide' => p != null && (s?.fideRated ?? false) && p.fideId.isEmpty,
      _ => false,
    };
    for (final group in _groups) {
      final saved = c.workspaceState.read(_groupPref(group));
      if (saved == null ? byDefault(group) : saved == 'open') {
        expanded.add(group);
      }
    }
    // A restored draft or move shows where it was being edited.
    for (final (key, _, _) in _fields) {
      if (groupOf(key) case final group? when draft.isEdited(key)) {
        expanded.add(group);
      }
    }
    moving = moveTo != null;
    if (groupOf(widget.focusField ?? '') case final group?) {
      expanded.add(group);
    }
  }

  void toggleGroup(String group) {
    final open = !expanded.contains(group);
    setState(() => open ? expanded.add(group) : expanded.remove(group));
    c.workspaceState.write(_groupPref(group), open ? 'open' : 'closed');
  }

  // Opened for no field in particular, the card stays at its top, where its
  // facts and warnings are.
  void focusRequestedField() =>
      showField(widget.focusField ?? 'name', scroll: widget.focusField != null);

  /// Puts the cursor in [field], opening the group it is in.
  void showField(String field, {bool scroll = true}) {
    final group = groupOf(field);
    if (group != null && !expanded.contains(group)) {
      setState(() => expanded.add(group));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node =
          fieldFocus[field] ?? (group == null ? null : groupFocus[group]);
      if (node == null) return;
      node.requestFocus();
      if (scroll && node.context != null) {
        Scrollable.ensureVisible(node.context!, alignment: 0.2);
      }
    });
  }

  final reason = TextEditingController();

  /// Why the TD allows this player in although their rating is outside the
  /// section's range.
  final allowReason = TextEditingController();
  late FormDraft draft;

  /// What the draft holds beside the player's own fields, as it starts.
  static const _aside = {'moveReason': '', 'moveTarget': '', 'allowReason': ''};
  final joinDraft = TextEditingController();
  final moveTarget = TextEditingController();
  String? error;

  /// The move form under the action row is open.
  bool moving = false;

  /// The chosen destination, and in a quad who exchanges places.
  String? moveTo;
  String? swapWith;
  int? moveRevision;
  String? pendingRating;
  Event? lookupSnapshot;

  /// Rule 28H advice from the last save, shown until the next edit.
  String? notice;

  /// US Chess lookup: in progress, result, or failure message.
  bool looking = false;
  MemberObservation? member;
  String? lookupError;
  int _lookupGeneration = 0;
  String _lastMemberIdText = '';

  void invalidateLookup() {
    _lookupGeneration++;
    looking = false;
    member = null;
    lookupSnapshot = null;
    pendingRating = null;
    lookupError = null;
  }

  void memberIdChanged() {
    final value = text['memberId']!.text;
    if (value == _lastMemberIdText) return;
    _lastMemberIdText = value;
    setState(invalidateLookup);
  }

  bool applyMember(MemberObservation observation, void Function(Player) save) {
    if (member != observation || widget.player == null) return false;
    final player = fresh;
    if (player.memberId != observation.id ||
        text['memberId']!.text.trim() != observation.id) {
      return false;
    }
    return attempt(() => save(player));
  }

  /// The last player added, confirmed under the add form, and what about
  /// it needs a second look: no section, a rating outside the range, a quad
  /// no longer of four.
  String? added, addedNote, _addedId;

  /// Whether what is said of the last player added still holds: Undo may
  /// have taken them back.
  bool get addedStands =>
      added != null && c.event!.players.any((p) => p.id == _addedId);

  /// The section a new player joins; null leaves them unsectioned.
  late String? joinSection = widget.sectionId;

  /// A late entry's byes for the rounds already paired, in half points:
  /// null gives a half point wherever the section's bye rules allow one.
  int? lateByePoints;

  TournamentController get c => widget.controller;
  Map<String, String> get values => text.map((k, v) => MapEntry(k, v.text));
  bool get dirty => !mapEquals(values, stored(widget.player));

  static Map<String, String> stored(Player? p) => {
    'name': p?.name ?? '',
    'memberId': p?.memberId ?? '',
    'rating': p == null ? '' : ratingText(p.rating),
    'state': p?.state ?? '',
    'memberExpires': p == null ? '' : membershipOnFile(p),
    'reportName': p?.reportName ?? '',
    'team': p?.team ?? '',
    'notes': p?.notes ?? '',
    'pairingRating': p == null || p.pairingRating == 0
        ? ''
        : '${p.pairingRating}',
    'prizeRating': p == null || p.prizeRating == 0 ? '' : '${p.prizeRating}',
    'ratingNote': p?.ratingNote ?? '',
    'foreignRating': p == null || p.foreignRating == 0
        ? ''
        : '${p.foreignRating}',
    'foreignFederation': p?.foreignFederation ?? '',
    'fixedBoard': p == null || p.fixedBoard == 0 ? '' : '${p.fixedBoard}',
    'fideId': p?.fideId ?? '',
    'fideStandard': p == null || p.fideStandard == 0 ? '' : '${p.fideStandard}',
    'fideRapid': p == null || p.fideRapid == 0 ? '' : '${p.fideRapid}',
    'fideBlitz': p == null || p.fideBlitz == 0 ? '' : '${p.fideBlitz}',
    'title': p?.title ?? '',
    'federation': p?.federation ?? '',
    'birthDate': p?.birthDate ?? '',
    'sex': p?.sex ?? '',
  };

  void load() {
    final v = stored(widget.player);
    for (final e in text.entries) {
      e.value.text = v[e.key]!;
    }
    error = null;
  }

  @override
  void initState() {
    super.initState();
    load();
    restoreDraft();
    _lastMemberIdText = text['memberId']!.text;
    text['memberId']!.addListener(memberIdChanged);
    openGroups();
    focusRequestedField();
  }

  void restoreDraft() {
    draft = FormDraft(
      c.workspaceState,
      'draft-player-${widget.player?.id ?? 'new'}',
      {
        ...text,
        'join': joinDraft,
        'moveReason': reason,
        'moveTarget': moveTarget,
        'allowReason': allowReason,
      },
      {...stored(widget.player), 'join': widget.sectionId ?? '', ..._aside},
    );
    moveTo = c.event!.sections.any((s) => s.id == moveTarget.text)
        ? moveTarget.text
        : null;
    joinSection = joinDraft.text.isEmpty ? null : joinDraft.text;
    if (!c.event!.sections.any((s) => s.id == joinSection)) joinSection = null;
  }

  void discardDraft() {
    draft.reset({
      ...stored(widget.player),
      'join': widget.sectionId ?? '',
      ..._aside,
    });
    joinSection = widget.sectionId;
    moveTo = null;
    swapWith = null;
    moving = false;
    setState(() {
      error = null;
      heldOpen = false;
    });
    if (widget.player == null) fieldFocus['name']!.requestFocus();
  }

  @override
  void didUpdateWidget(PlayerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (old.focusField != widget.focusField ||
        old.player?.id != widget.player?.id) {
      focusRequestedField();
    }
    if (old.controller != widget.controller ||
        old.player?.id != widget.player?.id ||
        (old.player?.memberId != widget.player?.memberId &&
            widget.player?.memberId != text['memberId']!.text.trim())) {
      invalidateLookup();
    }
    if (old.player?.id != widget.player?.id) {
      applyAfterFrame(old.player);
      draft.dispose();
      notice = null;
      heldOpen = false;
      moving = false;
      moveTo = null;
      swapWith = null;
      moveRevision = null;
      reason.clear();
      member = null;
      lookupError = null;
      load();
      restoreDraft();
      openGroups();
    } else {
      draft.reconcile(stored(widget.player));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    window = Scaffold.maybeOf(context);
  }

  @override
  void dispose() {
    applyAfterFrame(widget.player);
    draft.dispose();
    for (final node in [...fieldFocus.values, ...groupFocus.values]) {
      node.dispose();
    }
    joinDraft.dispose();
    moveTarget.dispose();
    for (final t in text.values) {
      t.dispose();
    }
    reason.dispose();
    allowReason.dispose();
    super.dispose();
  }

  Player get fresh => c.event!.player(widget.player!.id);

  /// Runs a change, showing any failure in the panel, with the cursor in the
  /// field at fault.
  bool attempt(void Function() change) {
    try {
      change();
      if (error != null) setState(() => error = null);
      return true;
    } catch (e) {
      setState(() => error = plainMessage(e));
      if (e case FieldProblem(:final field)) showField(field);
      return false;
    }
  }

  /// An edit of a player already in the event. A half-typed new player is
  /// never registered by leaving; it stays a draft.
  @override
  bool get unsaved {
    final p = widget.player;
    return p != null &&
        (c.event?.players.any((x) => x.id == p.id) ?? false) &&
        _fields.any((f) => draft.isEdited(f.$1));
  }

  /// Applies the pending edit as one change and says so with Undo.
  @override
  bool saveEdit() {
    final head = c.graph.head;
    if (!commit()) return false;
    if (c.graph.head != head) showUndoNotice(context, c, savedNotice(fresh));
    return true;
  }

  /// Called by the view holding this card before it closes it or shows
  /// another player. False, with the reason shown in the card, when the edit
  /// cannot be saved, so the view keeps the card open.
  bool applyEdits() => saveBeforeLeaving();

  static String savedNotice(Player p) => 'Saved ${p.name}’s changes';

  /// The window this card is in, where a notice can still be shown once
  /// the card itself is gone.
  ScaffoldState? window;

  /// The valid edit of [p] waiting in the fields, as the player it would
  /// save. Null when nothing is edited, or the edit cannot be saved as it
  /// stands. Reads only, so it is safe while widgets are being rebuilt.
  Player? waitingEdit(Player? p) {
    final e = c.event;
    if (p == null || e == null || !e.players.any((x) => x.id == p.id)) {
      return null;
    }
    final now = e.player(p.id), current = stored(now);
    if (draft.conflicts(current).isNotEmpty) return null;
    final v = {
      for (final (key, _, _) in _fields)
        key: draft.isEdited(key) ? text[key]!.text : current[key]!,
    };
    if (_fields.every((f) => v[f.$1] == current[f.$1])) return null;
    try {
      return editedPlayer(v, now);
    } on TournamentException {
      return null;
    }
  }

  /// Saves [p]'s valid pending edit when the card goes away without its
  /// view asking first: another tool takes the panel, or the page changes.
  /// That happens while widgets are being rebuilt, so the save waits for the
  /// frame to end. An edit that cannot be saved stays a draft on the player.
  void applyAfterFrame(Player? p) {
    final saved = waitingEdit(p);
    if (saved == null) return;
    final controller = c, key = draft.key, scaffold = window;
    final id = controller.event!.id, revision = controller.event!.revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final e = controller.event;
        if (e == null || e.id != id || e.revision != revision) return;
        controller.savePlayer(saved);
        controller.workspaceState.write(key, '');
        if (scaffold != null && scaffold.mounted) {
          showUndoNotice(scaffold.context, controller, savedNotice(saved));
        }
      } on TournamentException {
        // Refused, as when the event has closed: the draft stays.
      } catch (error, stack) {
        Diagnostics.record(
          'apply player edit',
          'failed',
          context: {'player': saved.id},
          error: error,
          stack: stack,
        );
      }
    });
  }

  /// The player the field values [v] describe: [existing] with them applied,
  /// or a new player. Throws why they cannot be saved.
  Player editedPlayer(Map<String, String> v, Player? existing) {
    final rating = parseRating(v['rating']!);
    if (v['name']!.trim().isEmpty) {
      throw const FieldProblem('name', 'Enter the player\'s name.');
    }
    if (rating == null) {
      throw const FieldProblem('rating', 'Enter a rating number, or UNR.');
    }
    final state = v['state']!.trim().toUpperCase();
    if (state.isNotEmpty && !isStateCode(state)) {
      throw const FieldProblem(
        'state',
        'Enter the state as two letters, like MA.',
      );
    }
    int assigned(String key, String label) {
      final value = v[key]!.trim();
      if (value.isEmpty) return 0;
      final n = int.tryParse(value);
      if (n == null || n < 0 || n > 4000) {
        throw FieldProblem(
          key,
          'Enter the $label as a number, or leave it blank.',
        );
      }
      return n;
    }

    // Paired FIDE sections rank by the FIDE ratings: they stay, like the
    // rating.
    final fixed = existing != null && fideRatingsLocked(c.event!, existing)
        ? existing
        : null;
    // A date typed here is the director's word for it; the one on file, from
    // US Chess or elsewhere, stays as it is.
    final memberId = v['memberId']!.trim();
    Map<String, dynamic>? membership;
    if (v['memberExpires'] != stored(existing)['memberExpires']) {
      final expires = parseMembershipDate(v['memberExpires']!);
      if (expires == null) {
        throw const FieldProblem(
          'memberExpires',
          'Enter the membership expiration date as YYYY-MM-DD, like 2027-03-31, or Life.',
        );
      }
      if (expires.isNotEmpty && !isMemberId(memberId)) {
        throw const FieldProblem(
          'memberId',
          'Enter the US Chess ID the membership expiration date belongs to.',
        );
      }
      membership = statedMembership(
        memberId,
        expires,
        provider: membershipByHand,
      );
    }
    var saved = (existing ?? Player(id: c.newId(), name: '')).copy(
      name: v['name']!.trim(),
      memberId: memberId,
      // A locked rating keeps its value, whatever a restored draft says.
      rating: existing != null && ratingLockedFor(existing)
          ? existing.rating
          : rating,
      state: state,
      reportName: v['reportName']!.trim(),
      team: v['team']!.trim(),
      notes: v['notes']!,
      pairingRating: assigned('pairingRating', 'pairing rating'),
      prizeRating: assigned('prizeRating', 'prize rating'),
      ratingNote: v['ratingNote']!.trim(),
      foreignRating: assigned('foreignRating', 'foreign rating'),
      foreignFederation: v['foreignFederation']!.trim(),
      fixedBoard: assigned('fixedBoard', 'fixed board number'),
      fideId: v['fideId']!.trim(),
      fideStandard:
          fixed?.fideStandard ??
          assigned('fideStandard', 'FIDE standard rating'),
      fideRapid: fixed?.fideRapid ?? assigned('fideRapid', 'FIDE rapid rating'),
      fideBlitz: fixed?.fideBlitz ?? assigned('fideBlitz', 'FIDE blitz rating'),
      title: v['title']!.trim(),
      federation: v['federation']!.trim().toUpperCase(),
      birthDate: v['birthDate']!.trim(),
      sex: v['sex']!.trim(),
    );
    if (membership != null) {
      saved = saved.copy(membershipEvidence: membership);
    }
    if (fideFieldsProblem(saved) case final problem?) {
      throw TournamentException(problem);
    }
    return saved;
  }

  /// Saves pending field edits. Returns false and shows why if invalid.
  bool commit() {
    final adding = widget.player == null;
    final current = stored(adding ? null : fresh);
    late Map<String, String> v;
    if (!attempt(() {
      v = draft.prepareSave(
        current,
        labels: {for (final field in _fields) field.$1: field.$2},
      );
    })) {
      return false;
    }
    if (!_fields.any((field) => draft.isEdited(field.$1))) {
      if (adding) fieldFocus['name']!.requestFocus();
      return true;
    }
    ({String? into, String? problem, String? note}) joined = (
      into: null,
      problem: null,
      note: null,
    );
    final ok = attempt(() {
      final saved = editedPlayer(v, adding ? null : fresh);
      if (adding) {
        joined = addNew(saved);
        _addedId = saved.id;
      } else {
        c.savePlayer(saved);
      }
      notice = c.playerNotice;
      // Show the saved capitals rather than leaving the panel looking unsaved.
      if (!adding) {
        text['state']!.text = saved.state;
        text['memberExpires']!.text = membershipOnFile(saved);
      }
      // No part of this save: they stay a draft until they are used.
      final waiting = {
        for (final t in [reason, moveTarget, allowReason]) t: t.text,
      };
      draft.reset({
        ...stored(adding ? null : saved),
        'join': joinSection ?? '',
        ..._aside,
      });
      waiting.forEach((field, typed) => field.text = typed);
    });
    // What the last one did would read as if this one were in too.
    if (!ok && adding) setState(() => added = null);
    // The add form clears for the next player.
    if (ok && adding) {
      setState(() {
        addedNote = joined.note;
        added = joined.into == null
            ? v['name']!.trim()
            : '${v['name']!.trim()} to ${joined.into}';
        load();
        error = joined.problem;
      });
      fieldFocus['name']!.requestFocus();
    }
    return ok;
  }

  /// Adds a walk-up straight into [joinSection]. Returns where they went,
  /// or, when that cannot happen yet, why; the player is added either way.
  ({String? into, String? problem, String? note}) addNew(Player p) {
    final before = c.event!;
    final s = before.sections.where((s) => s.id == joinSection).firstOrNull;
    if (s == null) {
      c.savePlayer(p);
      return (
        into: null,
        problem: null,
        note: before.sections.isEmpty
            ? null
            : '${p.name} is in no section yet, so no round will pair them. '
                  'Choose Move… on their card.',
      );
    }
    try {
      c.addPlayer(
        p,
        s.id,
        lateByes: {
          if (lateByePoints == 0)
            for (var r = 1; r <= s.rounds.length; r++) r: 0,
        },
      );
      final now = c.event!;
      // Said where the note under the button may be out of sight.
      if (boardsNote(before, now) case final moved?) {
        showNotice(context, c, moved);
      }
      final note = [
        ?eligibilityProblem(
          now,
          p,
          now.sections.firstWhere((x) => x.id == s.id),
        ),
        ?rosterNote(now, {s.id}, before: before),
      ].join(' ');
      return (into: s.name, problem: null, note: note.isEmpty ? null : note);
    } catch (error) {
      // Refuses again, for the form to show, when the entry is at fault.
      c.savePlayer(p);
      return (
        into: null,
        note: null,
        problem:
            'Added ${p.name}, but not to ${s.name} yet. ${plainMessage(error)}',
      );
    }
  }

  void pickSection(String? target) {
    if (target == null || !commit()) return;
    setState(() {
      moving = true;
      moveTo = target;
      moveTarget.text = target;
      moveRevision = c.event!.revision;
      swapWith = null;
    });
  }

  /// The entry the walk-up being typed looks to be already, by US Chess ID or
  /// by name, and where it is. Two people can share a name, so it only says
  /// so; with an ID on both, the IDs decide.
  String? walkUpTwin() {
    final name = text['name']!.text, id = text['memberId']!.text.trim();
    final e = c.event!;
    bool idsDecide(Player p) => isMemberId(id) && isMemberId(p.memberId);
    final twin =
        e.players.where((p) => idsDecide(p) && p.memberId == id).firstOrNull ??
        e.players
            .where((p) => !idsDecide(p) && nearlySameName(p.name, name))
            .firstOrNull;
    if (twin == null) return null;
    final s = e.sectionOf(twin.id);
    return 'Already in ${s?.name ?? 'this event'}: ${twin.name}, '
        '${ratingText(twin.rating)}${twin.withdrawn ? ', withdrawn' : ''}';
  }

  /// Why the walk-up being typed would be outside [s]'s rating range, or
  /// null; nothing until a rating is entered.
  String? walkUpRangeProblem(Section s) {
    final typed = text['rating']!.text.trim();
    if (typed.isEmpty) return null;
    final rating = parseRating(typed);
    if (rating == null) return null;
    return eligibilityProblem(
      c.event!,
      Player(id: '', name: text['name']!.text.trim(), rating: rating),
      s,
    );
  }

  /// K03: why [p] is outside [s]'s rating range, with Allow and a reason;
  /// or the exception already recorded, which Flag again takes back.
  List<Widget> rangeNotice(BuildContext context, Player p, Section s) {
    final colors = Theme.of(context).colorScheme;
    final attention = attentionColor(colors);
    if (s.rangeExceptions[p.id] case final why?) {
      return [
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Allowed in ${s.name} outside its rating range: $why',
              key: const ValueKey('panel-range-allowed'),
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
            TextButton(
              key: const ValueKey('panel-range-flag'),
              onPressed: () => attempt(() => c.allowOutsideRange(p.id, '')),
              child: const Text('Flag again'),
            ),
          ],
        ),
      ];
    }
    final problem = eligibilityProblem(c.event!, p, s);
    if (problem == null) return const [];
    void allow() {
      if (allowReason.text.trim().isEmpty) {
        setState(() => error = 'Record why ${p.name} may play in ${s.name}.');
        return;
      }
      if (attempt(() => c.allowOutsideRange(p.id, allowReason.text))) {
        allowReason.clear();
      }
    }

    return [
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, size: 16, color: attention),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$problem Move them, or allow them in with a reason.',
              key: const ValueKey('panel-range-problem'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: attention,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('panel-range-reason'),
              controller: allowReason,
              decoration: InputDecoration(
                labelText: 'Reason to allow in ${s.name}',
                isDense: true,
              ),
              onEditingComplete: keepCursor,
              onSubmitted: (_) => allow(),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('panel-range-allow'),
            onPressed: allow,
            child: const Text('Allow'),
          ),
        ],
      ),
    ];
  }

  void confirmMove() {
    if (moveRevision != null && moveRevision != c.event!.revision) {
      setState(() {
        error = 'The event changed. Choose the section and review again.';
        moveTo = null;
        swapWith = null;
      });
      return;
    }
    final before = c.event!, target = moveTo!, other = swapWith;
    if (attempt(
      () => other != null
          ? c.swapPlayers(
              widget.player!.id,
              other,
              moveRevision ?? before.revision,
            )
          : c.movePlayers(
              [widget.player!.id],
              target,
              reason: moveReasonOf(reason.text),
              // The form has said which pairings go with it.
              unpair: true,
            ),
    )) {
      cancelMove();
      showUndoNotice(
        context,
        c,
        moveNotice(
          before,
          c.event!,
          widget.player!.id,
          target: target,
          swapWith: other,
        ),
      );
    }
  }

  void cancelMove() => setState(() {
    moving = false;
    moveTo = null;
    swapWith = null;
    moveTarget.clear();
    reason.clear();
  });

  Future<void> lookup() async {
    if (!commit()) return;
    final controller = c;
    final playerId = fresh.id, memberId = fresh.memberId;
    final eventId = controller.event!.id;
    final generation = ++_lookupGeneration;
    bool current() =>
        mounted &&
        generation == _lookupGeneration &&
        c == controller &&
        c.event?.id == eventId &&
        widget.player?.id == playerId &&
        text['memberId']!.text.trim() == memberId &&
        c.event!.players.any((p) => p.id == playerId && p.memberId == memberId);
    setState(() {
      expanded.add('uschess');
      looking = true;
      lookupSnapshot = c.event!;
      pendingRating = null;
      member = null;
      lookupError = null;
    });
    try {
      final found = await widget.memberLookup(memberId);
      if (!current()) return;
      if (found?.id == memberId) {
        c.recordMembership(eventId, playerId, found!.toJson());
      }
      setState(() {
        member = found?.id == memberId ? found : null;
        if (found == null) lookupError = 'key';
        if (found != null && found.id != memberId) {
          lookupError = 'The returned member does not match the requested ID.';
        }
      });
    } catch (e) {
      if (current()) setState(() => lookupError = plainMessage(e));
    } finally {
      if (current()) setState(() => looking = false);
    }
  }

  static const ratingLockedNote =
      'This section is paired, so the pairing rating stays.';

  /// Once the player is paired, the pairing rating is fixed, as with the
  /// US Chess rating chips.
  bool get ratingLocked {
    final p = widget.player;
    return p != null && ratingLockedFor(p);
  }

  bool ratingLockedFor(Player p) => pairingRatingFixed(c.event!, p);

  /// The ID and the rating, typed one after the other: Tab goes straight from
  /// one to the next, and the ID's buttons between them come after.
  Widget idAndRating() => FocusTraversalGroup(
    policy: OrderedTraversalPolicy(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, key) in const ['memberId', 'rating'].indexed)
          FocusTraversalOrder(
            order: NumericFocusOrder(i + 1),
            child: field(key),
          ),
      ],
    ),
  );

  Widget field(String key) {
    final (_, label, lines) = _fields.firstWhere((f) => f.$1 == key);
    if (key == 'foreignFederation') {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: PlainSelect<String>(
          key: const ValueKey('panel-foreignFederation'),
          value: text[key]!.text,
          label: label,
          hint: 'Choose',
          options: [
            const SelectOption('', 'None'),
            for (final f in foreignFederations.entries)
              SelectOption(f.key, f.value),
          ],
          onChanged: (v) => setState(() => text[key]!.text = v),
        ),
      );
    }
    if (key == 'title' || key == 'sex') {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: PlainSelect<String>(
          key: ValueKey('panel-$key'),
          value: text[key]!.text,
          label: label,
          options: key == 'title'
              ? [
                  const SelectOption('', 'None'),
                  for (final t in fideTitles) SelectOption(t, t),
                ]
              : const [
                  SelectOption('', 'Unknown'),
                  SelectOption('m', 'Male'),
                  SelectOption('w', 'Female'),
                ],
          onChanged: (v) => setState(() => text[key]!.text = v),
        ),
      );
    }
    final locked =
        (key == 'rating' && ratingLocked) ||
        (_narrow.contains(key) &&
            widget.player != null &&
            fideRatingsLocked(c.event!, fresh));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: TextField(
            key: ValueKey('panel-$key'),
            controller: text[key],
            focusNode: fieldFocus[key],
            autofocus: key == (widget.focusField ?? 'name'),
            maxLines: lines,
            readOnly: locked,
            textCapitalization: key == 'state' || key == 'federation'
                ? TextCapitalization.characters
                : TextCapitalization.none,
            decoration: InputDecoration(
              labelText: label,
              helperText: locked && key == 'rating' ? ratingLockedNote : null,
              // Notes under a field wrap in the narrow card, never clip.
              helperMaxLines: 8,
              alignLabelWithHint: lines > 1,
              // Three FIDE ratings share one row of the 360px panel.
              // Set and readable, with the reason below it: not greyed out.
              fillColor: locked
                  ? Theme.of(context).colorScheme.surfaceContainerHigh
                  : null,
              suffixIcon: locked
                  ? Icon(
                      Icons.lock_outline,
                      size: 16,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    )
                  : null,
              suffixIconConstraints: const BoxConstraints(minWidth: 32),
              contentPadding: _narrow.contains(key)
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 8)
                  : null,
            ),
            onChanged: (_) => setState(() => heldOpen = false),
            onEditingComplete: keepCursor,
            onSubmitted: (_) => commit(),
          ),
        ),
        if (key == 'memberId')
          FocusTraversalOrder(
            order: const NumericFocusOrder(3),
            child: MemberIdentityLookup(
              key: ValueKey('player-identity-${widget.player?.id ?? 'new'}'),
              id: text['memberId']!,
              name: text['name'],
              lookup: (id) => widget.identityLookup(id),
              search: widget.memberSearch,
              onSelected: (member) => setState(() {
                text['memberId']!.text = member.id;
              }),
            ),
          ),
      ],
    );
  }

  /// The Assigned ratings group's closed summary.
  static String assignedSummary(Player p) {
    final parts = [
      if (p.pairingRating > 0) 'Pairing ${p.pairingRating}',
      if (p.prizeRating > 0) 'Prize ${p.prizeRating}',
      if (p.foreignRating > 0)
        '${p.foreignFederation.isEmpty ? 'Foreign' : p.foreignFederation} ${p.foreignRating}',
      if (p.computer) 'Computer',
    ];
    return parts.isEmpty ? 'None' : parts.join(' · ');
  }

  /// A group's closed summary: the value, or "None".
  String summaryOf(String key) {
    final value = text[key]!.text.trim();
    return value.isEmpty ? 'None' : value.split('\n').first;
  }

  static const _narrow = {'fideStandard', 'fideRapid', 'fideBlitz'};

  /// The FIDE group's closed summary: title, the rating the section uses
  /// (or the standard one), federation; or what is missing.
  String fideSummary(Player p, Section? s) {
    if (p.fideId.isEmpty) {
      return (s?.fideRated ?? false) ? 'FIDE ID needed' : 'No FIDE ID';
    }
    final category = s == null ? null : sectionFideCategory(c.event!, s);
    final rating = fideRating(p, category);
    return [
      if (p.title.isNotEmpty) p.title,
      rating > 0
          ? '$rating ${(category ?? FideCategory.standard).label.toLowerCase()}'
          : 'FIDE unrated',
      if (p.federation.isNotEmpty) p.federation,
    ].join(' · ');
  }

  List<Widget> fideFields(Player p, Section? s, TextStyle muted) {
    Widget rating(String key) => Expanded(child: field(key));
    return [
      field('fideId'),
      FideListFinder(
        key: ValueKey('fide-finder-${p.id}'),
        controller: c,
        playerId: p.id,
        // What the TD has typed, saved or not.
        name: () => text['name']!.text,
        fideId: () => text['fideId']!.text,
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          rating('fideStandard'),
          const SizedBox(width: 8),
          rating('fideRapid'),
          const SizedBox(width: 8),
          rating('fideBlitz'),
        ],
      ),
      if (fideRatingsLocked(c.event!, p))
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'FIDE ratings stay as they were when round 1 was paired.',
            style: muted,
          ),
        ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: field('title')),
          const SizedBox(width: 8),
          Expanded(child: field('federation')),
        ],
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: field('birthDate')),
          const SizedBox(width: 8),
          Expanded(child: field('sex')),
        ],
      ),
    ];
  }

  DisclosureGroup group(
    String id,
    String title,
    List<Widget> children, {
    String? summary,
    Color? summaryColor,
  }) => DisclosureGroup(
    key: ValueKey('group-$id'),
    title: title,
    open: expanded.contains(id),
    onToggle: () => toggleGroup(id),
    focusNode: groupFocus[id],
    summary: summary,
    summaryColor: summaryColor,
    children: children,
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(color: colors.onSurfaceVariant, fontSize: 13);
    final problem = error == null && notice == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error ?? notice!,
              key: ValueKey(error == null ? 'panel-notice' : 'panel-error'),
              style: TextStyle(
                color: error == null ? attentionColor(colors) : colors.error,
              ),
            ),
          );
    // Closing saves a player's pending edit; a problem keeps the card open.
    void close() {
      if (applyEdits()) widget.onClose();
    }

    final player = widget.player;
    if (player == null) {
      return SidePanel(
        title: 'Add player',
        onClose: close,
        children: [
          field('name'),
          // Its line is kept, so saying it moves nothing.
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              walkUpTwin() ?? ' ',
              key: const ValueKey('panel-already-in'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: attentionColor(colors)),
            ),
          ),
          idAndRating(),
          if (c.event!.sections.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: PlainSelect<String?>(
                key: const ValueKey('panel-join-section'),
                value: joinSection,
                label: 'Section',
                options: [
                  const SelectOption(null, 'Not in a section yet'),
                  for (final s in c.event!.sections)
                    SelectOption(
                      s.id,
                      walkUpRangeProblem(s) == null
                          ? s.name
                          : '${s.name} · outside its rating range',
                    ),
                ],
                onChanged: (v) => setState(() {
                  joinSection = v;
                  joinDraft.text = v ?? '';
                }),
              ),
            ),
            // A section already paired: the entry starts next round, and
            // the rounds missed are byes the TD chooses here.
            if (c.event!.sections.where((s) => s.id == joinSection).firstOrNull
                case final s? when s.rounds.isNotEmpty)
              Padding(
                key: const ValueKey('panel-late-entry'),
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.rounds.length == 1
                          ? '${s.name} has paired round 1. They are paired '
                                'from round 2 and take a bye for round 1.'
                          : '${s.name} has paired rounds 1–${s.rounds.length}. '
                                'They are paired from round '
                                '${s.rounds.length + 1} and take a bye for '
                                'each round missed.',
                      style: muted,
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<int>(
                      key: const ValueKey('panel-late-byes'),
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 1, label: Text('½-point byes')),
                        ButtonSegment(value: 0, label: Text('0-point byes')),
                      ],
                      selected: {lateByePoints ?? 1},
                      onSelectionChanged: (v) =>
                          setState(() => lateByePoints = v.first),
                    ),
                    if ((lateByePoints ?? 1) == 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Half a point where the section\'s bye rules allow '
                          'it, otherwise zero. Change any round afterwards on '
                          'their card.',
                          style: muted,
                        ),
                      ),
                  ],
                ),
              ),
            if (c.event!.sections.where((s) => s.id == joinSection).firstOrNull
                case final s? when fifthPlayerNote(s) != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${fifthPlayerNote(s)}',
                  key: const ValueKey('panel-join-fifth'),
                  style: TextStyle(fontSize: 13, color: attentionColor(colors)),
                ),
              ),
            if (c.event!.sections.where((s) => s.id == joinSection).firstOrNull
                case final s? when walkUpRangeProblem(s) != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${walkUpRangeProblem(s)} You can still add them and '
                  'allow them in from their card.',
                  key: const ValueKey('panel-join-range'),
                  style: TextStyle(fontSize: 13, color: attentionColor(colors)),
                ),
              ),
          ],
          group(
            'more',
            'More details',
            [
              field('state'),
              field('memberExpires'),
              field('reportName'),
              if (hasFideSection(c.event!)) field('fideId'),
              field('team'),
              field('notes'),
            ],
            summary:
                [
                  for (final key in [
                    'state',
                    'memberExpires',
                    'reportName',
                    'fideId',
                    'team',
                    'notes',
                  ])
                    if (text[key]!.text.trim().isNotEmpty) key,
                ].isEmpty
                ? hasFideSection(c.event!)
                      ? 'State, FIDE ID, team, notes'
                      : 'State, team, notes'
                : 'Filled in',
          ),
          const SizedBox(height: 12),
          Row(
            spacing: 8,
            children: [
              FilledButton(onPressed: commit, child: const Text('Add')),
              // Beside the button just pressed, where it is seen; there is
              // no draft to discard then.
              if (addedStands && !draft.dirty)
                Expanded(
                  child: Text(
                    'Added $added',
                    key: const ValueKey('panel-added'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    // Two lines are no taller than the button.
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.3,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Flexible(
                  child: TextButton(
                    onPressed: draft.dirty ? discardDraft : null,
                    child: const Text('Discard draft'),
                  ),
                ),
            ],
          ),
          // Under the buttons, so the first keystroke moves nothing.
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DraftStatus(draft: draft, pending: 'Player not added yet'),
          ),
          ?problem,
          if (addedNote case final note? when addedStands)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                note,
                key: const ValueKey('panel-added-note'),
                style: TextStyle(color: attentionColor(colors)),
              ),
            ),
        ],
      );
    }
    final e = c.event!, p = player, s = e.sectionOf(p.id);
    final membership = MembershipSummary(p, eventDate: e.lastDate);
    final checkedAt = p.membershipEvidence['id'] == p.memberId
        ? DateTime.tryParse('${p.membershipEvidence['retrievedAt']}')
        : null;
    final checked = checkedAt != null && p.memberId.isNotEmpty;
    final open = openRounds(e, p);
    // Posted rounds the player sat out with a bye that is theirs to set (a
    // late entry's, a round before they moved in, or one paired while they
    // were withdrawn): round and half points.
    final missed = [
      if (s != null)
        for (final round in s.rounds)
          if (!round.games.any((g) => g.white == p.id || g.black == p.id))
            for (final bye in round.byes)
              if (bye.player == p.id &&
                  !bye.allocated &&
                  (isLateEntry(bye) ||
                      bye.reason == 'Missed round' ||
                      bye.reason == 'Withdrawn' && !p.withdrawn))
                (round.number, bye.points),
    ];
    // The round paired and not started that has them at a board, or sitting
    // out as the odd player: a bye in it means pairing it again. So does
    // playing after all in one they [asked] to sit out.
    final waiting = unstartedRound(e, p.id);
    final out =
        waiting != null &&
        s!.rounds.last.byes.any((b) => b.player == p.id && !b.allocated);
    final seated = out ? null : waiting;
    final asked = out && p.byes.containsKey(waiting) ? waiting : null;
    final avoided = [
      for (final other in e.players)
        if (other.id != p.id &&
            (p.avoid.contains(other.id) || other.avoid.contains(p.id)))
          other,
    ];
    final byes = [
      for (final r in open)
        if (p.byes[r] case final points?) 'R$r ${halves(points)}',
    ];
    final move = MoveFields(
      event: e,
      playerId: p.id,
      target: moveTo,
      swapWith: swapWith,
      reason: reason,
      onTarget: pickSection,
      onSwap: (v) => setState(() => swapWith = v),
      onSubmit: confirmMove,
    );
    final fact = TextStyle(fontSize: 13, color: colors.onSurface);
    TableRow factRow(String label, String value, {Color? color}) => TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 16, bottom: 4),
          child: Text(label, style: muted),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(value, style: fact.copyWith(color: color)),
        ),
      ],
    );

    return SidePanel(
      title: p.name,
      onClose: close,
      footer: [
        // Down here with Save, so typing never pushes the card down.
        if (dirty || error != null || notice != null) ...[
          DraftStatus(
            draft: draft,
            pending: !dirty
                ? null
                : heldOpen
                ? 'Not saved yet'
                : 'Not saved yet · saves when this card closes',
          ),
          ?problem,
          if (dirty && heldOpen)
            const HeldOpenNote(key: ValueKey('player-card-held')),
          if (dirty)
            Wrap(
              spacing: 8,
              children: [
                FilledButton(onPressed: commit, child: const Text('Save')),
                TextButton(
                  onPressed: discardDraft,
                  child: const Text('Discard draft'),
                ),
              ],
            ),
        ],
      ],
      children: [
        // Who this is and the two decisions TDs make about a player mid-event.
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${s?.name ?? 'Not in a section'} · ${ratingText(p.rating)}'
              '${p.pairingRating > 0 ? ' · pairs as ${p.pairingRating}' : ''}'
              '${p.prizeRating > 0 ? ' · prizes as ${p.prizeRating}' : ''}'
              '${p.computer ? ' · computer' : ''}',
              style: muted,
            ),
            if (p.withdrawn) const StatusPill('Withdrawn'),
          ],
        ),
        if (s != null) ...rangeNotice(context, p, s),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in statusActions(e, [p.id]))
              OutlinedButton(
                key: ValueKey('panel-${action.name}'),
                onPressed: () {
                  late ({String title, String message}) done;
                  if (!attempt(() => done = applyStatus(c, action, [p.id]))) {
                    return;
                  }
                  if (action != StatusAction.remove) {
                    showUndoNotice(context, c, done.message);
                    return;
                  }
                  if (widget.onRemoved case final removed?) {
                    removed(done.title, done.message);
                  } else {
                    close();
                  }
                },
                child: Text(statusLabel(e, action, [p.id])),
              ),
            if (e.sections.length > (s == null ? 0 : 1))
              OutlinedButton(
                key: const ValueKey('panel-move'),
                onPressed: moving
                    ? cancelMove
                    : () => setState(() => moving = true),
                child: const Text('Move…'),
              ),
          ],
        ),
        if (moving)
          Container(
            key: const ValueKey('panel-move-form'),
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                move,
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      key: const ValueKey('panel-confirm-move'),
                      onPressed: move.ready ? confirmMove : null,
                      child: Text(move.actionLabel),
                    ),
                    TextButton(
                      onPressed: cancelMove,
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        field('name'),
        idAndRating(),
        if (widget.ratingReview case final review? when review.active)
          PlayerRatingReview(
            draft: review,
            player: p,
            onBack: widget.onBackToReview ?? close,
          ),
        field('state'),
        const SizedBox(height: 8),
        if (missed.isNotEmpty)
          group(
            'missed',
            'Rounds missed',
            [
              Text(
                'Paired without ${p.name}. Each counts as a bye of the '
                'points chosen.',
                style: muted,
              ),
              const SizedBox(height: 8),
              ByeGrid(
                key: const ValueKey('missed-bye-grid'),
                rounds: [for (final (r, _) in missed) r],
                byes: {for (final (r, points) in missed) r: points},
                rows: const [(0, '0'), (1, '½')],
                onToggle: (r, points) =>
                    attempt(() => c.reserveBye(p.id, r, points)),
              ),
            ],
            summary: [
              for (final (r, points) in missed) 'R$r ${halves(points)}',
            ].join(', '),
          ),
        if (s != null)
          if (pairingReasons(e, s, p.id) case final why?)
            group('pairing', 'Round ${why.round} pairing', [
              if (why.facts.isNotEmpty)
                Table(
                  columnWidths: const {
                    0: FlexColumnWidth(2),
                    1: FlexColumnWidth(3),
                  },
                  children: [
                    for (final (label, value) in why.facts)
                      factRow(label, value),
                  ],
                ),
              for (final line in why.reasons)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(line),
                ),
              const SizedBox(height: 8),
            ], summary: why.summary),
        if (s != null && s.rounds.isNotEmpty)
          if (playerGames(e, s, p.id) case final games when games.isNotEmpty)
            group(
              'games',
              'Games',
              [
                Table(
                  key: const ValueKey('panel-games'),
                  columnWidths: const {
                    0: IntrinsicColumnWidth(),
                    1: IntrinsicColumnWidth(),
                    2: IntrinsicColumnWidth(),
                    3: FlexColumnWidth(),
                  },
                  children: [
                    for (final g in games)
                      TableRow(
                        children: [
                          for (final (text, style) in [
                            ('R${g.round}', muted),
                            (
                              g.mark,
                              fact.copyWith(fontWeight: FontWeight.w600),
                            ),
                            (g.color, muted),
                            (g.opponent, fact),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(
                                right: 12,
                                bottom: 6,
                              ),
                              child: Text(text, style: style),
                            ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
              summary: pointsText(cumulativeScores(e, s, p.id).lastOrNull ?? 0),
            ),
        // Withdrawn players take zero-point byes; the pill already says so.
        if (showsByes(e, p))
          group('byes', 'Byes', [
            if (open.isNotEmpty)
              ByeGrid(
                rounds: open,
                byes: p.byes,
                onToggle: (r, points) => attempt(
                  () => p.byes[r] == points
                      ? c.cancelBye(p.id, r)
                      : c.reserveBye(p.id, r, points),
                ),
              )
            else if (seated == null && asked == null)
              Text(
                'Every round is paired, so no bye can be given. A player who '
                'does not play a started round forfeits the game.',
                key: const ValueKey('no-byes-left'),
                style: muted,
              ),
            // FIDE checklist VCL.17: a full-point bye is allowed but
            // deprecated, and the arbiter is told so when it is given.
            if (s != null && s.fideRated && open.any((r) => p.byes[r] == 2))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'FIDE deprecates full-point byes. Round ${[for (final r in open)
                    if (p.byes[r] == 2) r].join(', ')} scores a win without a game; a half-point bye is the usual choice.',
                  key: const ValueKey('fide-full-bye-warning'),
                  style: muted.copyWith(color: colors.error),
                ),
              ),
            if (s != null) ...[
              const SizedBox(height: 8),
              Text(
                'Section rules: ${s.byeRules.describe()}.',
                key: const ValueKey('bye-policy'),
                style: muted,
              ),
            ],
            if (seated != null) ...[
              const SizedBox(height: 12),
              Text(
                'Round $seated is paired and not started. A bye in it unpairs '
                'the round, so create pairings again afterwards. One Undo '
                'takes back both.',
                style: muted,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final points in const [1, 0])
                    OutlinedButton(
                      key: ValueKey('unpair-bye-$points'),
                      onPressed: () {
                        final before = e;
                        if (!attempt(() => c.unpairForBye(p.id, points))) {
                          return;
                        }
                        showUndoNotice(
                          context,
                          c,
                          [
                            '${p.name} has a ${halves(points)}-point bye in '
                                'round $seated.',
                            ?unpairedNote(before, c.event!),
                          ].join(' '),
                        );
                      },
                      child: Text(
                        'Unpair and give ${halves(points)}-point bye',
                      ),
                    ),
                ],
              ),
            ],
            if (asked != null) ...[
              const SizedBox(height: 12),
              Text(
                'Round $asked is paired with a bye for ${p.name} and not '
                'started. Playing in it unpairs the round, so create pairings '
                'again afterwards. One Undo takes back both.',
                style: muted,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  key: const ValueKey('unpair-play'),
                  onPressed: () {
                    final before = e;
                    if (!attempt(() => c.unpairToPlay(p.id))) return;
                    showUndoNotice(
                      context,
                      c,
                      [
                        '${p.name} plays in round $asked.',
                        ?unpairedNote(before, c.event!),
                      ].join(' '),
                    );
                  },
                  child: Text('Unpair and play round $asked'),
                ),
              ),
            ],
            // Rule 22C4: a half-point bye the player cannot take back; 22C5:
            // once cancelled, a win in that round counts as a draw for prizes.
            for (final r in open)
              if (p.byes[r] == 1 || p.irrevocableByes.contains(r))
                PlainCheckRow(
                  key: ValueKey('irrevocable-$r'),
                  title: Text(
                    p.byes[r] == null
                        ? 'Round $r irrevocable bye cancelled: a win counts as a draw for prizes'
                        : 'Round $r bye is irrevocable',
                  ),
                  value: p.irrevocableByes.contains(r),
                  onChanged: (v) => attempt(
                    () => switch (p.byes[r]) {
                      final points? => c.reserveBye(
                        p.id,
                        r,
                        points,
                        irrevocable: v,
                      ),
                      null => c.cancelBye(p.id, r, irrevocable: v),
                    },
                  ),
                ),
            const SizedBox(height: 8),
          ], summary: byes.isEmpty ? 'None' : byes.join(' · ')),
        group(
          'uschess',
          'US Chess',
          [
            Table(
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              children: [
                factRow(
                  'Expires',
                  checked
                      ? [membership.label, ?membership.warning].join(' · ')
                      : membership.label,
                  color: membership.attention
                      ? membershipColor(colors, membership)
                      : null,
                ),
                if (checked)
                  factRow(
                    p.membershipEvidence['provider'] == membershipByHand
                        ? 'Entered'
                        : p.membershipEvidence['provider'] == membershipFromList
                        ? 'Imported'
                        : 'Checked',
                    checkedAt.toIso8601String().substring(0, 10),
                  ),
                if (p.ratingEvidence['supplementDate'] case final date?)
                  factRow('Supplement', '$date')
                else if (plainRatingEvidence(p.ratingEvidence).isNotEmpty)
                  factRow(
                    'Registration',
                    '${p.ratingEvidence['registrationRating'] ?? p.rating}',
                  ),
                // The rating not in use; the Players table switches.
                if (ratingChoice(p) case final choice?)
                  choice.usingSupplement
                      ? factRow('Entered', ratingText(choice.entered))
                      : factRow(
                          'US Chess',
                          '${choice.supplement} · ${choice.supplementDate}',
                        ),
              ],
            ),
            if (p.memberId.isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('panel-member-lookup'),
                  onPressed: looking ? null : lookup,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(looking ? 'Checking…' : 'Refresh from US Chess'),
                ),
              ),
              if (lookupError == 'key')
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Needs a US Chess API key.', style: muted),
                      const SizedBox(height: 8),
                      ApiKeyField(onSaved: lookup),
                    ],
                  ),
                )
              else if (lookupError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    lookupError!,
                    style: TextStyle(color: colors.error),
                  ),
                ),
              if (member case final m?) ...[
                const SizedBox(height: 12),
                Text(
                  m.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Supplement ${m.supplementDate ?? 'date unavailable'}',
                  style: muted,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (m.state case final st?
                        when isStateCode(st) && st != p.state)
                      ActionChip(
                        chipAnimationStyle: noChipAnimation,
                        label: Text('Use state $st'),
                        onPressed: () => applyMember(
                          m,
                          (player) => c.savePlayer(player.copy(state: st)),
                        ),
                      ),
                    if (m.reportName case final rn?
                        when rn != playerReportName(p))
                      ActionChip(
                        chipAnimationStyle: noChipAnimation,
                        label: Text('Report as $rn'),
                        tooltip:
                            'Use the US Chess spelling on the rating report',
                        onPressed: () => applyMember(
                          m,
                          (player) => c.savePlayer(player.copy(reportName: rn)),
                        ),
                      ),
                    if (m.fideId case final fid?
                        when (FideMode.of(context) || hasFideSection(e)) &&
                            isFideId(fid) &&
                            fid != p.fideId)
                      ActionChip(
                        key: const ValueKey('use-uscf-fide-id'),
                        chipAnimationStyle: noChipAnimation,
                        label: Text('Use FIDE ID $fid, title and federation'),
                        onPressed: () => applyMember(
                          m,
                          (player) => c.savePlayer(
                            m.fideIdentityInto(player, replaceFideId: true),
                          ),
                        ),
                      ),
                    if (m.name.isNotEmpty && m.name != p.name)
                      ActionChip(
                        chipAnimationStyle: noChipAnimation,
                        label: Text('Use name ${m.name}'),
                        onPressed: () => applyMember(
                          m,
                          (player) => c.savePlayer(player.copy(name: m.name)),
                        ),
                      ),
                    for (final r in m.ratings.entries)
                      if (r.value != null)
                        ActionChip(
                          chipAnimationStyle: noChipAnimation,
                          avatar: m.alreadyApplied(p, r.key)
                              ? const Icon(Icons.check, size: 16)
                              : null,
                          label: Text('${r.key} ${r.value}'),
                          tooltip: 'Review this rating for pairings',
                          onPressed: m.alreadyApplied(p, r.key) || ratingLocked
                              ? null
                              : () => setState(() => pendingRating = r.key),
                        ),
                  ],
                ),
                if (ratingLocked)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(ratingLockedNote, style: muted),
                  ),
                if (pendingRating case final category?) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Confirm ${m.name} (${m.id}): ${p.rating} → ${m.ratings[category]} ($category).',
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () {
                      final snapshot = lookupSnapshot;
                      if (snapshot == null) return;
                      if (applyMember(
                        m,
                        (player) => c.applyReviewedRatings(
                          snapshot: snapshot,
                          observations: {player.id: m},
                          playerIds: {player.id},
                          category: category,
                        ),
                      )) {
                        setState(() => pendingRating = null);
                      }
                    },
                    child: const Text('Confirm rating change'),
                  ),
                ],
              ],
            ],
            const SizedBox(height: 16),
            field('memberExpires'),
            field('reportName'),
          ],
          summary: checked ? 'Expires ${membership.label}' : membership.label,
          summaryColor: membershipColor(colors, membership),
        ),
        if (hasFideSection(e) ||
            FideMode.of(context) &&
                (p.fideId.isNotEmpty ||
                    p.fideStandard + p.fideRapid + p.fideBlitz > 0))
          group(
            'fide',
            'FIDE',
            fideFields(p, s, muted),
            summary: fideSummary(p, s),
            summaryColor: (s?.fideRated ?? false) && p.fideId.isEmpty
                ? attentionColor(colors)
                : null,
          ),
        group('assigned', 'Assigned ratings', [
          Text(
            'An assigned rating is never lower than the published one. A pairing-only rating is not valid for prizes.',
            style: muted,
          ),
          const SizedBox(height: 4),
          field('pairingRating'),
          field('prizeRating'),
          field('ratingNote'),
          field('foreignRating'),
          field('foreignFederation'),
          Builder(
            builder: (context) {
              final foreign = int.tryParse(text['foreignRating']!.text.trim());
              final result = foreign == null || foreign <= 0
                  ? null
                  : convertForeignRating(
                      text['foreignFederation']!.text,
                      foreign,
                    );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (result != null)
                    Text(
                      result.rating == null
                          ? result.note
                          : 'Converted: ${result.rating}. ${result.note}',
                      key: const ValueKey('foreign-conversion'),
                      style: muted,
                    ),
                  if (result?.rating case final converted?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ActionChip(
                          key: const ValueKey('use-converted-rating'),
                          chipAnimationStyle: noChipAnimation,
                          label: Text('Use $converted as pairing rating'),
                          onPressed: () => setState(() {
                            text['pairingRating']!.text = '$converted';
                            if (text['ratingNote']!.text.trim().isEmpty) {
                              text['ratingNote']!.text = result!.note;
                            }
                          }),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          PlainCheckRow(
            key: const ValueKey('panel-computer'),
            title: const Text('Computer entrant'),
            subtitle: Text(
              'Computers never play each other and take only prizes '
              'designated for computers (rule 36).',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            value: p.computer,
            onChanged: (v) =>
                attempt(() => c.savePlayer(fresh.copy(computer: v))),
          ),
        ], summary: assignedSummary(p)),
        group(
          'requests',
          'Pairing requests',
          [
            field('fixedBoard'),
            // Rule 28S: a re-entry is a new entry for a person whose earlier
            // entry withdrew; the engine keeps them from meeting the earlier
            // entry's opponents again and restarts their colors.
            PlainSelect<String>(
              key: const ValueKey('panel-reentry'),
              label: 'Re-entry for',
              value: p.reentryOf,
              options: [
                const SelectOption('', 'Not a re-entry'),
                for (final other in c.event!.players.where(
                  (x) =>
                      x.id != p.id &&
                      x.withdrawn &&
                      (x.personId ?? x.id) != (p.personId ?? p.id),
                ))
                  SelectOption(other.id, '${other.name} (withdrawn)'),
              ],
              // The same person: a re-entry without an ID of its own takes
              // the earlier entry's, so the report shows one player.
              onChanged: (v) => attempt(() {
                final earlier = v.isEmpty ? null : c.event!.player(v);
                c.savePlayer(
                  fresh.copy(
                    reentryOf: v,
                    memberId: fresh.memberId.isEmpty && earlier != null
                        ? earlier.memberId
                        : fresh.memberId,
                  ),
                );
              }),
            ),
            const SizedBox(height: 8),
            // One person entered twice, noticed once the section was paired:
            // before that, Remove from event is the whole answer.
            if (removeBlocker(e, p.id) != null &&
                !p.notes.contains(duplicateNote))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PlainSelect<String>(
                  key: const ValueKey('panel-duplicate'),
                  label: 'Duplicate of',
                  value: '',
                  options: [
                    const SelectOption('', 'Not a duplicate entry'),
                    for (final other in [
                      ...e.players.where((x) => nearlySameName(x.name, p.name)),
                      ...e.players.where(
                        (x) => !nearlySameName(x.name, p.name),
                      ),
                    ])
                      if (other.id != p.id && !other.withdrawn)
                        SelectOption(other.id, other.name),
                  ],
                  onChanged: (v) {
                    if (v.isEmpty) return;
                    if (attempt(() => c.markDuplicate(p.id, v))) {
                      showUndoNotice(
                        context,
                        c,
                        '${p.name} is set aside as a duplicate of '
                        '${e.player(v).name}: withdrawn, and left out of the '
                        'rating report.',
                      );
                    }
                  },
                ),
              ),
            for (final other in avoided)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InputChip(
                    label: Text(other.name),
                    onDeleted: () =>
                        attempt(() => c.avoidPair(p.id, other.id, false)),
                    deleteButtonTooltipMessage:
                        'Allow pairing with ${other.name}',
                  ),
                ),
              ),
            // Typed, not scrolled: a club event has 100+ names.
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Autocomplete<Player>(
                key: ValueKey('avoid-${p.id}-${p.avoid.length}'),
                displayStringForOption: (o) => o.name,
                optionsBuilder: (value) {
                  final q = value.text.trim().toLowerCase();
                  if (q.isEmpty) return const [];
                  return e.players.where(
                    (o) =>
                        o.id != p.id &&
                        !p.avoid.contains(o.id) &&
                        o.name.toLowerCase().contains(q),
                  );
                },
                onSelected: (o) => attempt(() => c.avoidPair(p.id, o.id, true)),
                fieldViewBuilder: (context, text, focus, submit) => TextField(
                  key: const ValueKey('avoid-player'),
                  controller: text,
                  focusNode: focus,
                  decoration: const InputDecoration(
                    labelText: 'Avoid pairing with',
                  ),
                  onEditingComplete: keepCursor,
                  onSubmitted: (_) => submit(),
                ),
              ),
            ),
            if (avoided.isNotEmpty && s != null && hasFixedSchedule(s))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Everyone meets in a ${s.format == Format.quad ? 'quad' : 'round robin'}; move one of them to keep this.',
                  style: TextStyle(fontSize: 13, color: attentionColor(colors)),
                ),
              ),
            const SizedBox(height: 8),
          ],
          summary: avoided.isEmpty
              ? 'None'
              : avoided.length <= 2
              ? 'Avoid ${avoided.map((o) => o.name).join('; ')}'
              : 'Avoid ${avoided.length} players',
        ),
        group('team', 'Team', [field('team')], summary: summaryOf('team')),
        group('notes', 'Notes', [field('notes')], summary: summaryOf('notes')),
      ],
    );
  }
}

/// Bye requests as a small table: rounds across, points down (0, ½, 1).
/// A chosen cell fills and shows its points; choosing it again clears it.
class ByeGrid extends StatelessWidget {
  const ByeGrid({
    required this.rounds,
    required this.byes,
    required this.onToggle,
    this.rows = allRows,
    super.key,
  });
  final List<int> rounds;
  final Map<int, int> byes;

  /// Called with the round and the bye's points in halves.
  final void Function(int round, int points) onToggle;

  /// Rows in reading order; points are stored in halves.
  static const allRows = [(0, '0'), (1, '½'), (2, '1')];

  /// The points offered: every kind of bye, or fewer where only some apply.
  final List<(int, String)> rows;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context);
    final cell = scale.scale(32);
    final caption = TextStyle(
      fontSize: 12,
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget label(String text, {TextStyle? style}) => SizedBox(
      height: cell,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: style),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        key: const ValueKey('bye-grid'),
        defaultColumnWidth: FixedColumnWidth(cell),
        columnWidths: {0: FixedColumnWidth(scale.scale(64))},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            children: [
              label('Round', style: caption),
              for (final r in rounds)
                SizedBox(
                  height: scale.scale(24),
                  child: Center(child: Text('$r', style: caption)),
                ),
            ],
          ),
          for (final (points, mark) in rows)
            TableRow(
              key: ValueKey('panel-bye-$points'),
              children: [
                label(
                  '$mark pt',
                  style: const TextStyle(
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                for (final r in rounds)
                  ByeCell(
                    key: ValueKey('bye-$r-$points'),
                    mark: mark,
                    selected: byes[r] == points,
                    label: 'Round $r, $mark-point bye',
                    onPressed: () => onToggle(r, points),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One cell of the bye grid. Empty until chosen; chosen fills with ink and
/// shows the points. The ring outside the cell shows keyboard focus.
class ByeCell extends StatefulWidget {
  const ByeCell({
    required this.mark,
    required this.selected,
    required this.label,
    required this.onPressed,
    super.key,
  });
  final String mark;
  final bool selected;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<ByeCell> createState() => _ByeCellState();
}

class _ByeCellState extends State<ByeCell> {
  bool focused = false, hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final on = widget.selected;
    final side = MediaQuery.textScalerOf(context).scale(32);
    return Semantics(
      button: true,
      toggled: on,
      label: widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: widget.onPressed != null,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => focused = v),
        onShowHoverHighlight: (v) => setState(() => hovered = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: side,
            height: side,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: focused
                  ? Border.all(color: focusRing(colors), width: focusRingWidth)
                  : null,
            ),
            child: Container(
              width: side - 6,
              height: side - 6,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on
                    ? colors.onSurface
                    : hovered
                    ? colors.surfaceContainerHigh
                    : colors.surface,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: on ? colors.onSurface : colors.outline,
                ),
              ),
              child: on
                  ? Text(
                      widget.mark,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.surface,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
