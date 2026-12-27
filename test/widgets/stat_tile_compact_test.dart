import 'dart:io';

import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The real font: the test font is much wider than the text people see.
  setUpAll(() async {
    final font = File('lib/view/assets/fonts/Inter-Variable.ttf');
    await (FontLoader(
      'Inter',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
  });

  for (final (width, scale) in [(158.0, 1.0), (158.0, 1.2), (288.0, 2.0)]) {
    testWidgets(
      'Given a $width px tile at ${scale}x text, when it is compact, then it is shorter and still shows everything',
      (tester) async {
        Future<double> height({required bool compact}) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: StatTile(
                    icon: Icons.show_chart_rounded,
                    label: 'Weekly Weight Progress',
                    value: '1.5 kg',
                    caption: 'Last 7 days',
                    captionMaxLines: 5,
                    compact: compact,
                    detail: const LinearProgressIndicator(value: .5),
                    onTap: () {},
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          for (final text in tester.renderObjectList<RenderParagraph>(
            find.byType(RichText),
          )) {
            expect(text.didExceedMaxLines, isFalse);
          }
          final tile = tester.getRect(find.byType(StatTile));
          final bar = tester.getRect(find.byType(LinearProgressIndicator));
          final icon = tester.getRect(find.byType(IconBadge));
          final padding = compact ? 12.0 : 16.0;
          expect(bar.bottom, closeTo(tile.bottom - padding, 1.5));
          expect(icon.top, closeTo(tile.top + padding, 1.5));
          expect(icon.height, compact ? 30 : 36);
          return tile.height;
        }

        final regular = await height(compact: false);
        expect(await height(compact: true), lessThan(regular - 16));
        // Still a comfortable tap target.
        expect(tester.getSize(find.byType(StatTile)).height, greaterThan(48));
      },
    );
  }
}
