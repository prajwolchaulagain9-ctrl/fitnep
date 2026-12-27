import 'package:fitnep/view/client/widgets/client_quick_access.dart';
import 'package:fitnep/view/packages/widgets/package_tier_icon.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

/// The icon and its tint.
const _dark = {
  FitTopic.wellness: (Color(0xFFE9A0C1), Color(0xFF33242C)),
  FitTopic.workout: (Color(0xFFEBC875), Color(0xFF312A1B)),
  FitTopic.explore: (Color(0xFFB9A2ED), Color(0xFF272338)),
  FitTopic.progress: (Color(0xFF83CDD5), Color(0xFF1B2C30)),
};
const _light = {
  FitTopic.wellness: (Color(0xFF93386A), Color(0xFFFBE5EF)),
  FitTopic.workout: (Color(0xFF7A5212), Color(0xFFFAEECB)),
  FitTopic.explore: (Color(0xFF674D9A), Color(0xFFEBE4FA)),
  FitTopic.progress: (Color(0xFF1F626C), Color(0xFFDCF1F3)),
};

void main() {
  for (final theme in [AppTheme.dark, AppTheme.light]) {
    final dark = theme.brightness == Brightness.dark;

    testWidgets(
      'Given ${theme.brightness}, when Quick access shows, then each topic has its own readable pastel on a plain card',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(body: ClientQuickAccessCarousel()),
          ),
        );
        final context = tester.element(find.byType(ClientQuickAccessCarousel));
        final pastels = dark ? _dark : _light;
        expect(pastels.keys, unorderedEquals(FitTopic.values));
        for (final item in ClientQuickAccess.values) {
          final (icon, tint) = pastels[item.topic]!;
          final colors = fitTopicColors(context, item.topic);
          expect((colors.foreground, colors.background), (icon, tint));
          expect(tester.widget<Icon>(find.byIcon(item.icon)).color, icon);
          expect(_contrast(icon, tint), greaterThanOrEqualTo(4.5));
        }
        for (final card in tester.widgetList<Card>(find.byType(Card))) {
          expect(card.color, isNull);
        }
      },
    );

    testWidgets(
      'Given ${theme.brightness}, when tones, charts and progress bars show, then they are readable on cards and tracks',
      (tester) async {
        await tester.pumpWidget(MaterialApp(theme: theme, home: const Row()));
        final context = tester.element(find.byType(Row));
        final card = theme.cardTheme.color!;
        final track = theme.progressIndicatorTheme.linearTrackColor!;
        for (final tone in FitTone.values) {
          final colors = fitToneColors(context, tone);
          for (final surface in [colors.background, card]) {
            expect(
              _contrast(colors.foreground, surface),
              greaterThanOrEqualTo(4.5),
              reason: '$tone',
            );
          }
        }
        for (final bar in [
          theme.progressIndicatorTheme.color!,
          fitChartAccent(context),
          fitToneChartColor(context, FitTone.info),
          fitToneChartColor(context, FitTone.success),
          fitToneChartColor(context, FitTone.review),
        ]) {
          expect(_contrast(bar, card), greaterThanOrEqualTo(3));
          expect(_contrast(bar, track), greaterThanOrEqualTo(3));
        }
        expect(
          fitToneChartColor(context, FitTone.info),
          dark ? const Color(0xFF91B9F5) : const Color(0xFF4A7FCB),
        );
      },
    );

    testWidgets(
      'Given ${theme.brightness}, when package icons share a topic icon, then they keep the brand colour',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Row(
              children: [
                PackageTierIcon(packageName: 'Basic'),
                PackageTierIcon(packageName: 'Standard'),
              ],
            ),
          ),
        );
        final brand = fitToneColors(
          tester.element(find.byType(Row)),
          FitTone.brand,
        );
        for (final icon in tester.widgetList<Icon>(find.byType(Icon))) {
          expect(icon.color, brand.foreground);
        }
      },
    );
  }
}
