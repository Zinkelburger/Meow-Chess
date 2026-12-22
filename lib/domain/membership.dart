import 'model.dart';
import 'us_chess.dart';

/// Where an expiration date came from when US Chess did not give it.
const membershipByHand = 'Entered by hand',
    membershipFromList = 'Registration list';

/// What a life member's card or registration list says instead of a date.
const lifeMembership = 'Life';

/// Evidence for the [expiration] date (or [lifeMembership]) somebody read
/// off a card or a registration list, for the member [memberId]. A later
/// check with US Chess replaces it. Empty when there is nothing to record.
Json statedMembership(
  String memberId,
  String expiration, {
  required String provider,
  DateTime? now,
}) => expiration.isEmpty || !isMemberId(memberId)
    ? const {}
    : {
        'id': memberId,
        if (expiration == lifeMembership)
          'status': lifeMembership
        else
          'expiration': expiration,
        'retrievedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
        'provider': provider,
      };

/// The expiration date on file for [player]'s present ID as it is typed:
/// `YYYY-MM-DD`, [lifeMembership], or empty when there is none.
String membershipOnFile(Player player) {
  final evidence = player.membershipEvidence;
  if (evidence['id'] != player.memberId) return '';
  final date = evidence['expiration'];
  if (date is String && date.length >= 10) {
    final day = date.substring(0, 10);
    if (isEventDate(day)) return day;
  }
  return evidence['status'] == lifeMembership ? lifeMembership : '';
}

/// The expiration date [text] states: `2027-03-31`, `3/31/2027`, `3/31/27`,
/// or a month (`03/2027`, `2027-03`), which lasts to its end. Life members
/// have [lifeMembership]; nothing stated is empty. Null when unreadable.
String? parseMembershipDate(String text) {
  final t = text.trim().toLowerCase();
  if (const {'', '-', '--', '—', '?', 'n/a', 'na', 'none'}.contains(t)) {
    return '';
  }
  if (RegExp(r'^life(time)?( member)?$').hasMatch(t)) return lifeMembership;
  int? year, month, day;
  if (RegExp(r'^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?(?:[t ].*)?$').firstMatch(t)
      case final m?) {
    (year, month) = (int.parse(m[1]!), int.parse(m[2]!));
    day = m[3] == null ? null : int.parse(m[3]!);
  } else if (RegExp(
        r'^(\d{1,2})[/-](?:(\d{1,2})[/-])?(\d{4}|\d{2})(?: .*)?$',
      ).firstMatch(t)
      case final m? when m[2] != null || m[3]!.length == 4) {
    (year, month) = (int.parse(m[3]!), int.parse(m[1]!));
    day = m[2] == null ? null : int.parse(m[2]!);
    if (m[3]!.length == 2) year += 2000;
  }
  if (year == null || month == null || month < 1 || month > 12) return null;
  // Day 0 of the next month is the last of this one.
  day ??= DateTime.utc(year, month + 1, 0).day;
  final date =
      '${'$year'.padLeft(4, '0')}-${'$month'.padLeft(2, '0')}-'
      '${'$day'.padLeft(2, '0')}';
  return isEventDate(date) ? date : null;
}

/// Whether nothing is on file about the US Chess membership of [player]'s
/// present ID: neither a check nor a date somebody entered.
bool membershipUnchecked(Player player) =>
    isMemberId(player.memberId) &&
    (player.membershipEvidence['id'] != player.memberId ||
        player.membershipEvidence['retrievedAt'] == null);

/// A dated observation, never an assumption that a player is eligible to play.
/// [eventDate] is the event's last day. Once it has passed, expiry is judged
/// against it, so reviewing a past event flags only lapses that mattered then.
class MembershipSummary {
  MembershipSummary(Player player, {required String eventDate, DateTime? now}) {
    final evidence = player.membershipEvidence;
    if (!isMemberId(player.memberId)) {
      label = 'No US Chess ID';
      detail = 'Enter a US Chess ID, then check membership.';
      return;
    }
    if (evidence['id'] != player.memberId || evidence['retrievedAt'] == null) {
      label = 'Not checked';
      detail =
          'Check membership to fetch the expiration date from US Chess, or enter it on the player card.';
      return;
    }
    final expiration = evidence['expiration'];
    final status = evidence['status'] as String?;
    final validDate = expiration is String && isEventDate(expiration);
    final today = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    final past = isEventDate(eventDate) && eventDate.compareTo(today) < 0;
    final expired =
        validDate && expiration.compareTo(past ? eventDate : today) < 0;
    final expiresBeforeEvent =
        validDate &&
        !past &&
        isEventDate(eventDate) &&
        expiration.compareTo(eventDate) < 0;
    final expiringThisMonth =
        validDate &&
        !expired &&
        !past &&
        expiration.substring(0, 7) == today.substring(0, 7);
    final inactive = membershipStatusStopsPlay(status);
    severity = expired || inactive
        ? MembershipSeverity.error
        : expiringThisMonth || expiresBeforeEvent
        ? MembershipSeverity.warning
        : MembershipSeverity.normal;
    warning = expired
        ? past
              ? 'Expired before event ended'
              : 'Expired'
        : inactive
        ? 'Status: $status'
        : expiringThisMonth
        ? 'Expires this month'
        : expiresBeforeEvent
        ? 'Expires before event ends'
        : null;
    final stated = const {
      membershipByHand,
      membershipFromList,
    }.contains(evidence['provider']);
    final life = status == lifeMembership;
    label = validDate
        ? expiration
        : life
        ? 'Life member'
        : 'Date unavailable';
    detail = [
      validDate
          ? 'Expires $expiration.'
          : life
          ? 'Life member.'
          : 'US Chess returned no readable expiration date.',
      if (expired)
        past
            ? 'Expired before the event ended ($eventDate).'
            : 'Expired as of today.',
      if (expiringThisMonth) 'Expires this month.',
      if (expiresBeforeEvent) 'Expires before the event ends ($eventDate).',
      if (stated)
        '${evidence['provider']}, ${'${evidence['retrievedAt']}'.split('T').first}. Not checked with US Chess.'
      else ...[
        'Membership status: ${status ?? 'unknown'}.',
        'Checked ${evidence['retrievedAt']} · ${evidence['provider'] ?? 'US Chess'}.',
      ],
    ].join('\n');
  }

  late final String label, detail;
  MembershipSeverity severity = MembershipSeverity.normal;
  bool get attention => severity != MembershipSeverity.normal;
  String? warning;
}

enum MembershipSeverity { normal, warning, error }

/// US Chess member statuses under which a member cannot play rated games.
/// Every other status (`Active`, `RevokedButCanPlay`, a record just created
/// as `NewFromLogin` or `NewFromImport`, or one this version does not know)
/// is left to the expiration date.
const _stoppingStatuses = {
  'expired',
  'deceased',
  'duplicateid',
  'suspended',
  'revoked',
  'inactive',
};

/// Whether [status], as US Chess reports it, means the member cannot play.
bool membershipStatusStopsPlay(String? status) =>
    status != null && _stoppingStatuses.contains(status.trim().toLowerCase());

/// Why US Chess would not accept [player] in an event ending on [eventDate],
/// from the last membership check of their current ID: the expiration date
/// that fell before the event ended, or a status that stops play. Null when
/// the membership was good, or was never checked.
String? membershipLapse(Player player, String eventDate) {
  final evidence = player.membershipEvidence;
  if (!isMemberId(player.memberId) ||
      evidence['id'] != player.memberId ||
      evidence['retrievedAt'] == null) {
    return null;
  }
  final expiration = evidence['expiration'];
  if (expiration is String &&
      isEventDate(expiration) &&
      isEventDate(eventDate) &&
      expiration.compareTo(eventDate) < 0) {
    return 'expired $expiration';
  }
  final status = evidence['status'];
  if (status is String && membershipStatusStopsPlay(status)) {
    return 'status $status';
  }
  return null;
}
