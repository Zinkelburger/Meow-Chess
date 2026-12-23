import 'package:flutter/services.dart';

/// Loads the app's own font, for a test about what fits: the test font is
/// twice as wide. Call it from `setUpAll`.
Future<void> loadInter() async {
  final inter = FontLoader('Inter');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
  }
  await inter.load();
}
