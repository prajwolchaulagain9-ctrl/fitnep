import 'dart:io';

import 'package:fitnep/view/follow_up_style.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The approved light mode, with its soft pastels of 2026-12-27. A dark mode
/// change must never need a new value here: give dark mode its own value.
const _lightScheme = <String, int>{
  'primary': 0xFF52613B,
  'onPrimary': 0xFFF9FAF3,
  'primaryContainer': 0xFFE9EDDC,
  'onPrimaryContainer': 0xFF242A20,
  'primaryFixed': 0xFFCFEDA1,
  'primaryFixedDim': 0xFFB4D088,
  'onPrimaryFixed': 0xFF121F00,
  'onPrimaryFixedVariant': 0xFF374E14,
  'secondary': 0xFF674D9A,
  'onSecondary': 0xFFFFFFFF,
  'secondaryContainer': 0xFFEBE4FA,
  'onSecondaryContainer': 0xFF674D9A,
  'secondaryFixed': 0xFFDCE7C7,
  'secondaryFixedDim': 0xFFC0CAAC,
  'onSecondaryFixed': 0xFF161E0A,
  'onSecondaryFixedVariant': 0xFF414A32,
  'tertiary': 0xFF2F5C94,
  'onTertiary': 0xFFFFFFFF,
  'tertiaryContainer': 0xFFE0EBFC,
  'onTertiaryContainer': 0xFF2F5C94,
  'tertiaryFixed': 0xFFBCECE6,
  'tertiaryFixedDim': 0xFFA0D0CA,
  'onTertiaryFixed': 0xFF00201E,
  'onTertiaryFixedVariant': 0xFF1F4E4A,
  'error': 0xFF8E303C,
  'onError': 0xFFFFFFFF,
  'errorContainer': 0xFFF9E8E8,
  'onErrorContainer': 0xFF8E303C,
  'surface': 0xFFFBFAF5,
  'onSurface': 0xFF242A20,
  'surfaceDim': 0xFFDADBD0,
  'surfaceBright': 0xFFFAFAEE,
  'surfaceContainerLowest': 0xFFFFFEF9,
  'surfaceContainerLow': 0xFFF5F5EC,
  'surfaceContainer': 0xFFF0F1E8,
  'surfaceContainerHigh': 0xFFEDF0E4,
  'surfaceContainerHighest': 0xFFE8EDDF,
  'onSurfaceVariant': 0xFF565F52,
  'outline': 0xFF7A8272,
  'outlineVariant': 0xFFDADDCF,
  'shadow': 0xFF000000,
  'scrim': 0xFF000000,
  'inverseSurface': 0xFF30382A,
  'onInverseSurface': 0xFFF1F2E8,
  'inversePrimary': 0xFFB1C5B5,
  'surfaceTint': 0xFF52613B,
  'background': 0xFFFAFAEE,
  'onBackground': 0xFF1A1C16,
  'surfaceVariant': 0xFFE1E4D5,
};

const _lightControls = <String, int>{
  'scaffold': 0xFFF5F5EC,
  'splash': 0x2452613B,
  'highlight': 0x0D52613B,
  'focus': 0x1F52613B,
  'hover': 0x0F52613B,
  'appBar': 0xFFF5F5EC,
  'systemBar': 0xFFF5F5EC,
  'card': 0xFFFBFAF5,
  'cardBorder': 0xFFDADDCF,
  'textSelection': 0x3852613B,
  'field': 0xFFF0F1E8,
  'fieldFocused': 0xFFE8EDDF,
  'fieldHover': 0x0F52613B,
  'fieldBorder': 0xFF7A8272,
  'fieldBorderFocused': 0xFF52613B,
  'fieldBorderError': 0xFF8E303C,
  'filled': 0xFF52613B,
  'filledText': 0xFFF9FAF3,
  'filledPressed': 0x24F9FAF3,
  'outlinedText': 0xFF52613B,
  'outlinedBorder': 0xFF7A8272,
  'textButton': 0xFF52613B,
  'chip': 0xFFE8EDDF,
  'chipSelected': 0xFFEBE4FA,
  'chipBorder': 0xFFDADDCF,
  'chipBorderSelected': 0xFF674D9A,
  'segmentSelected': 0xFFEBE4FA,
  'segmentText': 0xFF242A20,
  'segmentTextSelected': 0xFF674D9A,
  'segmentBorder': 0xFF7A8272,
  'badge': 0xFF52613B,
  'badgeText': 0xFFF9FAF3,
  'popupMenu': 0xFFF0F1E8,
  'menu': 0xFFF0F1E8,
  'divider': 0xFFDADDCF,
  'dialog': 0xFFFBFAF5,
  'datePicker': 0xFFFBFAF5,
  'timePicker': 0xFFFBFAF5,
  'sheet': 0xFFFBFAF5,
  'sheetHandle': 0xFFDADDCF,
  'canvas': 0xFFFBFAF5,
  'tileIcon': 0xFF565F52,
  'tileSelectedText': 0xFF52613B,
  'tileSelected': 0xFFE0EBFC,
  'progress': 0xFF3E8A5E,
  'progressTrack': 0xFFE8EDDF,
  'icon': 0xFF565F52,
  'floatingButton': 0xFF52613B,
};

const _lightShared = <String, int>{
  'brandText': 0xFF52613B,
  'brandTint': 0xFFE9EDDC,
  'brandChart': 0xFF52613B,
  'successText': 0xFF276744,
  'successTint': 0xFFDDF0E5,
  'successChart': 0xFF3E8A5E,
  'warningText': 0xFF7A5212,
  'warningTint': 0xFFFAEECB,
  'warningChart': 0xFFBF7D1A,
  'dangerText': 0xFF8E303C,
  'dangerTint': 0xFFF9E8E8,
  'dangerChart': 0xFF8E303C,
  'infoText': 0xFF2F5C94,
  'infoTint': 0xFFE0EBFC,
  'infoChart': 0xFF4A7FCB,
  'reviewText': 0xFF674D9A,
  'reviewTint': 0xFFEBE4FA,
  'reviewChart': 0xFF8669C9,
  'neutralText': 0xFF565F52,
  'neutralTint': 0xFFE8EDDF,
  'neutralChart': 0xFF565F52,
  'chart': 0xFF4A7FCB,
  'heroStart': 0xFFE9EDDC,
  'heroEnd': 0xFFF1F2E7,
  'panel': 0xFFE8EDDF,
  'navigation': 0xFFFBFAF5,
  'navigationShadow': 0x24000000,
  'tabSelected': 0xFF52613B,
  'tabSelectedText': 0xFFF9FAF3,
  'tabSelectedBadge': 0xFFB1C5B5,
  'tabSelectedBadgeText': 0xFF242A20,
  'tabBadge': 0xFF52613B,
  'tabBadgeText': 0xFFF9FAF3,
  'choiceSelectedText': 0xFF674D9A,
  'choiceText': 0xFF565F52,
  'filterSelectedText': 0xFF674D9A,
  'filterText': 0xFF565F52,
  'actionChipText': 0xFF242A20,
  'snackBar': 0xFF30382A,
  'snackBarText': 0xFFF1F2E8,
  'snackBarAction': 0xFFB1C5B5,
  'followUpButton': 0xFF674D9A,
  'followUpButtonText': 0xFFFFFFFF,
  'followUpTonal': 0xFFE6E2E8,
  'followUpTonalText': 0xFF674D9A,
};

const _selected = {WidgetState.selected};
const _pressed = {WidgetState.pressed};
const _disabled = {WidgetState.disabled};
const _focused = {WidgetState.focused};

Map<String, int> _schemeColors(ColorScheme scheme) {
  final properties = DiagnosticPropertiesBuilder();
  scheme.debugFillProperties(properties);
  return {
    for (final property in properties.properties)
      if (property is ColorProperty) property.name!: property.value!.toARGB32(),
  };
}

Map<String, int> _controlColors(ThemeData theme) {
  final input = theme.inputDecorationTheme;
  final filled = theme.filledButtonTheme.style!;
  final outlined = theme.outlinedButtonTheme.style!;
  final segments = theme.segmentedButtonTheme.style!;
  final chip = theme.chipTheme;
  final chipSide = chip.side! as WidgetStateBorderSide;
  final colors = <String, Color?>{
    'scaffold': theme.scaffoldBackgroundColor,
    'splash': theme.splashColor,
    'highlight': theme.highlightColor,
    'focus': theme.focusColor,
    'hover': theme.hoverColor,
    'appBar': theme.appBarTheme.backgroundColor,
    'systemBar': theme.appBarTheme.systemOverlayStyle!.systemNavigationBarColor,
    'card': theme.cardTheme.color,
    'cardBorder': (theme.cardTheme.shape! as RoundedRectangleBorder).side.color,
    'textSelection': theme.textSelectionTheme.selectionColor,
    'field': WidgetStateProperty.resolveAs(input.fillColor, {}),
    'fieldFocused': WidgetStateProperty.resolveAs(input.fillColor, _focused),
    'fieldHover': input.hoverColor,
    'fieldBorder': input.enabledBorder!.borderSide.color,
    'fieldBorderFocused': input.focusedBorder!.borderSide.color,
    'fieldBorderError': input.errorBorder!.borderSide.color,
    'filled': filled.backgroundColor!.resolve({}),
    'filledText': filled.foregroundColor!.resolve({}),
    'filledPressed': filled.overlayColor!.resolve(_pressed),
    'outlinedText': outlined.foregroundColor!.resolve({}),
    'outlinedBorder': outlined.side!.resolve({})!.color,
    'textButton': theme.textButtonTheme.style!.foregroundColor!.resolve({}),
    'chip': chip.backgroundColor,
    'chipSelected': chip.selectedColor,
    'chipBorder': chipSide.resolve({})!.color,
    'chipBorderSelected': chipSide.resolve(_selected)!.color,
    'segmentSelected': segments.backgroundColor!.resolve(_selected),
    'segmentText': segments.foregroundColor!.resolve({}),
    'segmentTextSelected': segments.foregroundColor!.resolve(_selected),
    'segmentBorder': segments.side!.resolve({})!.color,
    'badge': theme.badgeTheme.backgroundColor,
    'badgeText': theme.badgeTheme.textColor,
    'popupMenu': theme.popupMenuTheme.color,
    'menu': theme.menuTheme.style!.backgroundColor!.resolve({}),
    'divider': theme.dividerTheme.color,
    'dialog': theme.dialogTheme.backgroundColor,
    'datePicker': theme.datePickerTheme.backgroundColor,
    'timePicker': theme.timePickerTheme.backgroundColor,
    'sheet': theme.bottomSheetTheme.backgroundColor,
    'sheetHandle': theme.bottomSheetTheme.dragHandleColor,
    'canvas': theme.canvasColor,
    'tileIcon': theme.listTileTheme.iconColor,
    'tileSelectedText': theme.listTileTheme.selectedColor,
    'tileSelected': theme.listTileTheme.selectedTileColor,
    'progress': theme.progressIndicatorTheme.color,
    'progressTrack': theme.progressIndicatorTheme.linearTrackColor,
    'icon': theme.iconTheme.color,
    'floatingButton': theme.floatingActionButtonTheme.backgroundColor,
  };
  return {
    for (final MapEntry(:key, :value) in colors.entries) key: value!.toARGB32(),
  };
}

/// What the shared components really draw, read from the widget tree.
Future<Map<String, int>> _sharedColors(
  WidgetTester tester,
  ThemeData theme,
) async {
  late BuildContext context;
  const chosen = Key('chosen'), other = Key('other');
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        bottomNavigationBar: FitTabBar(
          selectedIndex: 0,
          onSelected: (_) {},
          items: const [
            FitTabItem(
              key: Key('tab_0'),
              label: 'Home',
              icon: Icons.home_outlined,
              selectedIcon: Icons.home,
              badgeCount: 2,
            ),
            FitTabItem(
              key: Key('tab_1'),
              label: 'Clients',
              icon: Icons.people_outline,
              selectedIcon: Icons.people,
              badgeCount: 3,
            ),
          ],
        ),
        body: Builder(
          builder: (value) {
            context = value;
            return Column(
              children: [
                FitChoiceChips<int>(
                  options: const [0, 1],
                  selected: 0,
                  labelOf: (option) => 'Choice $option',
                  onSelected: (_) {},
                ),
                FilterChip(
                  label: const Text('Chosen', key: chosen),
                  selected: true,
                  onSelected: (_) {},
                ),
                FilterChip(
                  label: const Text('Other', key: other),
                  onSelected: (_) {},
                ),
                ActionChip(label: const Text('Action'), onPressed: () {}),
                const FitPanelTile(title: 'Panel'),
              ],
            );
          },
        ),
      ),
    ),
  );
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('Saved'),
      action: SnackBarAction(label: 'Undo', onPressed: () {}),
    ),
  );
  await tester.pumpAndSettle();

  Color text(Finder finder) => tester
      .renderObject<RenderParagraph>(
        find.descendant(
          of: finder,
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      )
      .text
      .style!
      .color!;
  Color tabFill(int index) => tester
      .widget<TextButton>(
        find.descendant(
          of: find.byKey(Key('tab_$index')),
          matching: find.byType(TextButton),
        ),
      )
      .style!
      .backgroundColor!
      .resolve({})!;
  Badge badge(int index) => tester.widget<Badge>(
    find.descendant(
      of: find.byKey(Key('tab_$index')),
      matching: find.byType(Badge),
    ),
  );
  final capsule =
      tester.widget<DecoratedBox>(find.byKey(fitTabBarCapsuleKey)).decoration
          as ShapeDecoration;
  final followUp = FollowUpStyle(context);
  final colors = <String, Color>{
    for (final tone in FitTone.values) ...{
      '${tone.name}Text': fitToneColors(context, tone).foreground,
      '${tone.name}Tint': fitToneColors(context, tone).background,
      '${tone.name}Chart': fitToneChartColor(context, tone),
    },
    'chart': fitChartAccent(context),
    'heroStart': fitHeroGradient(context).colors.first,
    'heroEnd': fitHeroGradient(context).colors.last,
    'panel': tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(FitPanelTile),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!,
    'navigation': capsule.color!,
    'navigationShadow': capsule.shadows!.single.color,
    'tabSelected': tabFill(0),
    'tabSelectedText': text(find.text('Home')),
    'tabSelectedBadge': badge(0).backgroundColor!,
    'tabSelectedBadgeText': badge(0).textColor!,
    'tabBadge': badge(1).backgroundColor!,
    'tabBadgeText': badge(1).textColor!,
    'choiceSelectedText': text(find.text('Choice 0')),
    'choiceText': text(find.text('Choice 1')),
    'filterSelectedText': text(find.byKey(chosen)),
    'filterText': text(find.byKey(other)),
    'actionChipText': text(find.text('Action')),
    'snackBar': tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(SnackBar),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!,
    'snackBarText': text(find.text('Saved')),
    'snackBarAction': text(find.text('Undo')),
    'followUpButton': followUp.action().backgroundColor!.resolve({})!,
    'followUpButtonText': followUp.action().foregroundColor!.resolve({})!,
    'followUpTonal': followUp.action(tonal: true).backgroundColor!.resolve({})!,
    'followUpTonalText': followUp
        .action(tonal: true)
        .foregroundColor!
        .resolve({})!,
  };
  return {
    for (final MapEntry(:key, :value) in colors.entries) key: value.toARGB32(),
  };
}

/// The lines whose colour differs, so a failure names the colour.
List<String> _changes(Map<String, int> before, Map<String, int> now) => [
  for (final key in {...before.keys, ...now.keys})
    if (before[key] != now[key])
      '$key: ${before[key]?.toRadixString(16)} is now '
          '${now[key]?.toRadixString(16)}',
];

void main() {
  test('Given light mode, when dark mode is redesigned, then every light theme colour stays the same', () {
    final light = AppTheme.light;
    expect(_changes(_lightScheme, _schemeColors(light.colorScheme)), isEmpty);
    expect(_changes(_lightControls, _controlColors(light)), isEmpty);
    final style = light.filledButtonTheme.style!;
    expect(style.backgroundColor!.resolve(_disabled), isNull);
    expect(style.foregroundColor!.resolve(_disabled), isNull);
  });

  testWidgets(
    'Given light mode, when dark mode is redesigned, then the shared components keep their light colours',
    (tester) async {
      expect(
        _changes(_lightShared, await _sharedColors(tester, AppTheme.light)),
        isEmpty,
      );
    },
  );

  test('Given the launch screens, when the app starts, then they match the first page in both modes', () {
    String hex(Color color) =>
        color.toARGB32().toRadixString(16).substring(2).toUpperCase();
    final light = hex(AppTheme.light.scaffoldBackgroundColor);
    final dark = hex(AppTheme.dark.scaffoldBackgroundColor);
    String read(String path) => File(path).readAsStringSync().toUpperCase();
    const res = 'android/app/src/main/res';
    expect(light, 'F5F5EC');
    expect(dark, '0B0C0F');
    expect(read('$res/values/colors.xml'), contains('#$light'));
    expect(read('$res/values-night/colors.xml'), contains('#$dark'));
    final web = read('web/index.html');
    expect('#$light'.allMatches(web), hasLength(2));
    expect('#$dark'.allMatches(web), hasLength(2));
    expect(web, contains('BODY { BACKGROUND-COLOR: #$dark; }'));
    final ios = File(
      'ios/Runner/Assets.xcassets/LaunchBackground.colorset/Contents.json',
    ).readAsStringSync();
    final parts = [
      for (final match in RegExp(
        r'"(?:red|green|blue)": "([\d.]+)"',
      ).allMatches(ios))
        (double.parse(match[1]!) * 255)
            .round()
            .toRadixString(16)
            .padLeft(2, '0')
            .toUpperCase(),
    ];
    expect(parts.take(3).join(), light);
    expect(parts.skip(3).join(), dark);
  });
}
