import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/domain/membership.dart';
import 'package:meow_chess/ui/player_panel.dart';

import '../application/late_entry_test.dart' show swiss;
import 'late_entry_panel_test.dart' show show;

void main() {
  Finder field(String key) => find.byKey(ValueKey('panel-$key'));

  testWidgets('a membership date typed on the card is kept', (tester) async {
    final c = swiss();
    addTearDown(c.dispose);
    final key = GlobalKey<PlayerPanelState>();
    await show(
      tester,
      PlayerPanel(
        key: key,
        controller: c,
        player: c.event!.player('p0'),
        focusField: 'memberExpires',
        onClose: () {},
      ),
    );
    await tester.enterText(field('memberExpires'), 'next spring');
    await tester.pump();
    expect(key.currentState!.commit(), isFalse);
    await tester.enterText(field('memberExpires'), '3/31/2027');
    await tester.pump();
    expect(key.currentState!.commit(), isTrue);
    await tester.pumpAndSettle();
    expect(membershipOnFile(c.event!.player('p0')), '2027-03-31');
    expect(
      tester.widget<TextField>(field('memberExpires')).controller!.text,
      '2027-03-31',
    );
  });
}
