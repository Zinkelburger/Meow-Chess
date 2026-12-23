import 'package:flutter_test/flutter_test.dart';
import 'package:meow_chess/application/last_changed.dart';

void main() {
  test('a change is dated in the words a person would use', () {
    final now = DateTime(2026, 12, 22, 0, 30);
    expect(lastChanged(DateTime(2026, 12, 22, 0, 5), now), 'today 00:05');
    // Yesterday by the calendar, though less than an hour ago.
    expect(lastChanged(DateTime(2026, 12, 21, 23, 59), now), 'yesterday 23:59');
    expect(lastChanged(DateTime(2026, 12, 20, 9), now), 'Sunday, December 20');
    expect(lastChanged(DateTime(2025, 12, 20, 9), now), 'December 20, 2025');
    // Yesterday can be in the year before.
    expect(
      lastChanged(DateTime(2025, 12, 31, 21, 10), DateTime(2026, 1, 1, 9)),
      'yesterday 21:10',
    );
    // A clock set back leaves a file from the future: a date, not nonsense.
    expect(lastChanged(DateTime(2026, 12, 24), now), 'Thursday, December 24');
  });
}
