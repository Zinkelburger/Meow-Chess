// A membership date can come from a card or a registration list, and a date
// nobody has looked at is said to be missing, not passed over.
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/event_check.dart';
import 'package:meow_chess/domain/membership.dart';
import 'package:meow_chess/domain/model.dart';
import 'package:meow_chess/infrastructure/dbf_export.dart';
import 'package:meow_chess/infrastructure/roster_import.dart';

import '../application/late_entry_test.dart' show finish, post, swiss;

void main() {
  test('dates are read as lists and cards write them', () {
    for (final (text, date) in [
      ('2027-03-31', '2027-03-31'),
      ('2027-03-31T00:00:00', '2027-03-31'),
      ('3/31/2027', '2027-03-31'),
      ('03/31/27', '2027-03-31'),
      ('02/2028', '2028-02-29'),
      ('2027-06', '2027-06-30'),
      ('Life', lifeMembership),
      ('', ''),
      ('n/a', ''),
      ('2/30/2027', null),
      ('13/2027', null),
      ('soon', null),
      ('27', null),
    ]) {
      expect(parseMembershipDate(text), date, reason: text);
    }
  });

  test('an Exp column is imported as the membership date', () {
    for (final header in ['Exp', 'Expires', 'Expiration Date']) {
      final rows = parseRoster(
        'Name,ID,Rating,$header\n'
        'Ann Lee,12345678,1500,3/31/2025\n'
        'Bo Diaz,12345679,1400,whenever\n'
        'Cy Park,,1300,3/31/2025\n',
      );
      final [ann, bo, cy] = [for (final r in rows) r.player!];
      expect(membershipOnFile(ann), '2025-03-31');
      expect(membershipLapse(ann, '2026-01-10'), contains('2025-03-31'));
      expect(rows[1].warnings, hasLength(1));
      expect(membershipUnchecked(bo), isTrue);
      // Without an ID there is no membership the date could belong to.
      expect(cy.membershipEvidence, isEmpty);
    }
  });

  test('a later check with US Chess replaces a date entered by hand', () {
    final p = Player(id: 'p', name: 'Ann', memberId: '12345678').copy(
      membershipEvidence: statedMembership(
        '12345678',
        '2027-01-31',
        provider: membershipByHand,
        now: DateTime.utc(2026, 1, 1),
      ),
    );
    expect(membershipUnchecked(p), isFalse);
    final summary = MembershipSummary(
      p,
      eventDate: '2026-02-01',
      now: DateTime.utc(2026, 1, 15),
    );
    expect(summary.label, '2027-01-31');
    expect(summary.detail, contains(membershipByHand));
    // The date goes with the ID it was entered for.
    expect(membershipOnFile(p.copy(memberId: '87654321')), '');
  });

  test('Check event and the export checklist name lapsed and unchecked '
      'memberships, and block nothing', () async {
    final c = swiss(count: 4, rounds: 1);
    addTearDown(c.dispose);
    await post(c);
    finish(c);
    final day = c.event!.lastDate;
    Player dated(Player p, String date) => p.copy(
      membershipEvidence: statedMembership(
        p.memberId,
        date,
        provider: membershipByHand,
      ),
    );
    List<String> found(Event e) => [
      for (final f in checkEvent(
        e,
      ).checks.firstWhere((x) => x.title.contains('memberships')).findings)
        f.message,
    ];
    List<ReportIssue> advice(Event e) => [
      for (final i in ratingIssues(e))
        if (i.message.contains('embership')) i,
    ];
    final [a, b, x, y] = c.event!.players;
    final mixed = c.event!.copy(
      players: [dated(a, '2001-01-31'), dated(b, '2099-01-31'), x, y],
    );
    expect(day.compareTo('2001-01-31'), greaterThan(0));
    final findings = found(mixed);
    expect(findings, hasLength(2));
    expect(findings.first, contains(a.name));
    expect(findings.last, allOf(contains(x.name), contains(y.name)));
    expect(findings.join(), isNot(contains(b.name)));
    final listed = advice(mixed);
    expect(listed, hasLength(2));
    expect(listed.every((i) => !i.blocking), isTrue);
    // Neither is optional: US Chess does not rate the section until then. A
    // lapse is fixed at its date, and one refresh checks everybody else.
    expect(listed.every((i) => i.holdsRating), isTrue);
    expect(
      [
        for (final i in listed)
          [for (final r in i.repairs) (r.destination, r.field)],
      ],
      [
        [(ReportDestination.player, 'memberExpires')],
        [(ReportDestination.players, null)],
      ],
    );
    expect(listed.first.message, contains(a.name));
    expect(listed.last.message, allOf(contains(x.name), contains(y.name)));

    final good = c.event!.copy(
      players: [for (final p in c.event!.players) dated(p, '2099-01-31')],
    );
    expect(found(good), isEmpty);
    expect(advice(good), isEmpty);
  });
}
