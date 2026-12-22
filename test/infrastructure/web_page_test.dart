import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a screen reader label never reaches past its own control', () {
    // The web engine writes each label as unseen text over its control and
    // lets it overflow: Undo's, which names the last change, hung over the
    // panel below and took its clicks. No browser runs here, so this only
    // keeps the page from losing the rule that clips labels.
    final page = File('web/index.html').readAsStringSync();
    expect(
      page,
      matches(
        RegExp(
          r'flt-semantics:not\(:has\(flt-semantics\)\)\s*\{\s*overflow:\s*hidden\s*!important',
        ),
      ),
    );
  });
}
