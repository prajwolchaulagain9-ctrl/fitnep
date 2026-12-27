import 'dart:io';

import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Given the launch screens, then their dark background is the page background', () {
    final background = AppTheme.dark.scaffoldBackgroundColor;
    expect(
      File('android/app/src/main/res/values-night/colors.xml')
          .readAsStringSync(),
      contains('#0B0C0F'),
    );
    expect(
      File('web/index.html').readAsStringSync(),
      contains('body { background-color: #0B0C0F; }'),
    );
    final ios = File(
      'ios/Runner/Assets.xcassets/LaunchBackground.colorset/Contents.json',
    ).readAsStringSync();
    for (final part in [background.r, background.g, background.b]) {
      expect(ios, contains('"${part.toStringAsFixed(6)}"'));
    }
  });
}
