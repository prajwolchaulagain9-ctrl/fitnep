import 'package:fitnep/view/follow_up_style.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Color _textColor(WidgetTester tester, String label) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: find.text(label), matching: find.byType(RichText)),
    )
    .text
    .style!
    .color!;

Color _materialColor(WidgetTester tester, Type owner) => tester
    .widget<Material>(
      find
          .descendant(of: find.byType(owner), matching: find.byType(Material))
          .first,
    )
    .color!;

Widget _dark(Widget child) => MaterialApp(
  theme: AppTheme.light,
  darkTheme: AppTheme.dark,
  themeMode: ThemeMode.dark,
  home: Scaffold(body: child),
);

const _background = Color(0xFF141615);
const _card = Color(0xFF1E2120);
const _featured = Color(0xFF262B29);
const _border = Color(0xFF2F3533);
const _text = Color(0xFFE6EAE8);
const _mutedText = Color(0xFF9FA8A4);
const _accent = Color(0xFF6FCF97);
const _filledButton = Color(0xFF5FB584);
const _onAccent = Color(0xFF10261A);
const _outline = Color(0xFF7C8682);
const _selectedFill = Color(0xFF263D32);
const _selectedText = Color(0xFF82D9AE);
const _purple = Color(0xFFBBA9EC);

const _tones = {
  FitTone.info: (Color(0xFF8FBCE6), Color(0xFF1C2B39)),
  FitTone.review: (_purple, Color(0xFF2B2540)),
  FitTone.warning: (Color(0xFFE6B566), Color(0xFF352A18)),
  FitTone.danger: (Color(0xFFF2A0A6), Color(0xFF3A2226)),
  FitTone.success: (Color(0xFF8ED3A8), Color(0xFF1F3228)),
  FitTone.brand: (_accent, _selectedFill),
  FitTone.neutral: (_mutedText, _border),
};

void main() {
  test('Given dark mode, then it uses the approved palette', () {
    final theme = AppTheme.dark;
    final colors = theme.colorScheme;
    expect(theme.scaffoldBackgroundColor, _background);
    expect(theme.cardTheme.color, _card);
    expect(theme.dialogTheme.backgroundColor, _card);
    expect(colors.surfaceContainerHigh, _featured);
    expect(theme.popupMenuTheme.color, _featured);
    expect(theme.dividerTheme.color, _border);
    expect(colors.outlineVariant, _border);
    expect(colors.outline, _outline);
    expect(colors.onSurface, _text);
    expect(colors.onSurfaceVariant, _mutedText);
    final filled = theme.filledButtonTheme.style!;
    expect(filled.backgroundColor!.resolve({}), _filledButton);
    expect(colors.primary, _accent);
    expect(filled.foregroundColor!.resolve({}), _onAccent);
    expect(theme.outlinedButtonTheme.style!.side!.resolve({})!.color, _outline);
    expect(
      theme.inputDecorationTheme.enabledBorder!.borderSide.color,
      _outline,
    );
  });

  test('Given dark surfaces, then text and controls stay readable', () {
    final colors = AppTheme.dark.colorScheme;
    for (final surface in [_background, _card, _featured, _border]) {
      for (final text in [
        _text,
        _mutedText,
        _accent,
        colors.secondary,
        colors.tertiary,
        colors.error,
      ]) {
        expect(
          _contrast(text, surface),
          greaterThanOrEqualTo(4.5),
          reason: '$text on $surface',
        );
      }
      expect(_contrast(_outline, surface), greaterThanOrEqualTo(3));
    }
    for (final (text, fill) in [
      (_selectedText, _selectedFill),
      (_onAccent, _accent),
      (_onAccent, _filledButton),
      (_onAccent, _selectedText),
      (colors.onSecondary, colors.secondary),
      (colors.onTertiary, colors.tertiary),
      (colors.onError, colors.error),
    ]) {
      expect(
        _contrast(text, fill),
        greaterThanOrEqualTo(4.5),
        reason: '$text on $fill',
      );
    }
    // Each surface is lighter than the one below it.
    final steps = [
      for (final surface in [_background, _card, _featured, _border])
        surface.computeLuminance(),
    ];
    expect(steps, [...steps]..sort());
    expect(steps.toSet(), hasLength(4));
  });

  testWidgets(
    'Given each tone in dark mode, then it keeps its own approved and readable colours',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        _dark(
          Builder(
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(_tones.keys, unorderedEquals(FitTone.values));
      for (final MapEntry(key: tone, value: (text, tint)) in _tones.entries) {
        final colors = fitToneColors(context, tone);
        expect(colors.foreground, text, reason: '$tone');
        expect(colors.background, tint, reason: '$tone');
        for (final surface in [tint, _card, _featured]) {
          expect(
            _contrast(text, surface),
            greaterThanOrEqualTo(4.5),
            reason: '$tone on $surface',
          );
        }
      }
      expect(fitHeroGradient(context).colors.toSet(), {_featured});
      expect(fitChartAccent(context), _accent);
      // Follow-ups use the shared greens; purple stays a category colour.
      final action = FollowUpStyle(context).action();
      expect(action.backgroundColor!.resolve({}), _filledButton);
      expect(action.foregroundColor!.resolve({}), _onAccent);
      final tonal = FollowUpStyle(context).action(tonal: true);
      expect(tonal.foregroundColor!.resolve({}), _accent);
      expect(
        _contrast(_accent, tonal.backgroundColor!.resolve({})!),
        greaterThanOrEqualTo(4.5),
      );
      expect(FollowUpStyle(context).violet, _purple);
    },
  );

  testWidgets('Given choices in dark mode, then the chosen one is sage green', (
    tester,
  ) async {
    await tester.pumpWidget(
      _dark(
        Column(
          children: [
            FitChoiceChips<int>(
              options: const [0, 1],
              selected: 0,
              labelOf: (option) => 'Choice $option',
              onSelected: (_) {},
            ),
            FilterChip(
              label: const Text('Filter'),
              selected: true,
              onSelected: (_) {},
            ),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Today')),
                ButtonSegment(value: 1, label: Text('This month')),
              ],
              selected: const {0},
              onSelectionChanged: (_) {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_textColor(tester, 'Choice 0'), _selectedText);
    expect(_textColor(tester, 'Choice 1'), _mutedText);
    expect(_textColor(tester, 'Filter'), _selectedText);
    expect(_textColor(tester, 'Today'), _selectedText);
    expect(_textColor(tester, 'This month'), _text);
    final theme = AppTheme.dark;
    expect(theme.chipTheme.selectedColor, _selectedFill);
    expect(theme.chipTheme.checkmarkColor, _selectedText);
    expect(
      theme.segmentedButtonTheme.style!.backgroundColor!.resolve({
        WidgetState.selected,
      }),
      _selectedFill,
    );
  });

  testWidgets(
    'Given a message and a panel in dark mode, then they use raised charcoal surfaces',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        _dark(
          Builder(
            builder: (value) {
              context = value;
              return const FitCard(child: FitPanelTile(title: 'Panel'));
            },
          ),
        ),
      );
      expect(_materialColor(tester, FitPanelTile), _featured);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Saved'),
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(_materialColor(tester, SnackBar), _border);
      expect(_textColor(tester, 'Saved'), _text);
      expect(_textColor(tester, 'Undo'), _accent);
    },
  );
}
