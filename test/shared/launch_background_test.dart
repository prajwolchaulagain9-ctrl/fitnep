import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Android 12 masks the splash icon to a circle, so a wordmark that reaches
  // past it would be cut off at every start.
  for (final (qualifier, theme) in [
    ('', AppTheme.light),
    ('-night', AppTheme.dark),
  ]) {
    test(
      'Given Android 12 in ${theme.brightness.name} mode, when the splash screen renders, then the wordmark fits the mask without a badge',
      () async {
        const resources = 'android/app/src/main/res';
        final styles = File('$resources/values$qualifier-v31/styles.xml');
        expect(
          styles.readAsStringSync(),
          isNot(contains('windowSplashScreenIconBackgroundColor')),
        );

        final file = File(
          '$resources/drawable$qualifier-mdpi/fitnep_splash_android12.png',
        );
        final codec = await ui.instantiateImageCodec(await file.readAsBytes());
        addTearDown(codec.dispose);
        final image = (await codec.getNextFrame()).image;
        addTearDown(image.dispose);
        expect((image.width, image.height), (288, 288));

        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!;
        final ink = theme.colorScheme.primary.toARGB32();
        final opaqueColors = <int>{};
        var maxRadiusSquared = 0.0;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            final offset = (y * image.width + x) * 4;
            final alpha = rgba.getUint8(offset + 3);
            if (alpha == 0) continue;
            final dx = x + .5 - image.width / 2;
            final dy = y + .5 - image.height / 2;
            maxRadiusSquared = math.max(maxRadiusSquared, dx * dx + dy * dy);
            if (alpha == 255) opaqueColors.add(rgba.getUint32(offset) >> 8);
          }
        }
        expect(opaqueColors, contains(ink & 0xFFFFFF));
        // Downsampling can shift edge colors slightly.
        for (final shift in [0, 8, 16]) {
          final expected = (ink >> shift) & 0xFF;
          final channel = opaqueColors.map((color) => (color >> shift) & 0xFF);
          expect(channel, everyElement(closeTo(expected, 16)));
        }
        expect(maxRadiusSquared, lessThan(96 * 96));
      },
    );
  }
}
