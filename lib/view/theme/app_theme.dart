import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:animations/animations.dart';

import 'app_tokens.dart';

/// FitNep's colour values. Screens do not use them directly: they read
/// `Theme.of(context).colorScheme`, or a `FitTone` for a status colour, so
/// light and dark mode both stay readable. Only the theme, the shared
/// components and the brand artwork refer to this class.
class AppColors {
  AppColors._();
  static Color statusTone(BuildContext context, Color tone) => Color.lerp(
    tone,
    Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : Colors.black,
    Theme.of(context).brightness == Brightness.dark ? .35 : .14,
  )!;
  static Color statusSurface(BuildContext context, Color tone, Color light) =>
      Theme.of(context).brightness == Brightness.dark
      ? Color.alphaBlend(
          tone.withValues(alpha: .14),
          Theme.of(context).colorScheme.surface,
        )
      : light;

  // Linen & Olive (light) and Pine & Mint (dark).
  static const primary = Color(0xFF4D5D34);
  static const darkPrimary = Color(0xFF88E0B8);
  static const primaryContainer = Color(0xFFE7EBD7);
  static const darkPrimaryContainer = Color(0xFF263F35);

  /// Accent for large graphics such as rings and charts.
  static const accent = Color(0xFF6C7F45);
  static const darkAccent = Color(0xFF69CBA8);

  // Match the existing light and dark launcher artwork.
  static const logoBackground = primaryContainer;
  static const logoForeground = Color(0xFF3B4C2D);
  static const darkLogoBackground = Color(0xFF263B31);
  static const darkLogoForeground = Color(0xFFABE6C2);

  // Backgrounds
  static const background = Color(0xFFF7F7F0);
  static const darkBackground = Color(0xFF131E19);
  static const surface = Color(0xFFFDFCF7);
  static const surfaceVariant = Color(0xFFE9ECDF);
  static const divider = Color(0xFFD5D8CB);
  static const fieldBorder = Color(0xFF727A66);

  /// Soft top-to-bottom wash used behind headers and hero sections.
  static const heroGradientStart = primaryContainer;
  static const heroGradientEnd = Color(0xFFEDF0E2);
  static const darkHeroGradientStart = darkPrimaryContainer;
  static const darkHeroGradientEnd = Color(0xFF23382F);

  // Text
  static const textPrimary = Color(0xFF1C2118);
  static const textSecondary = Color(0xFF50574A);

  // Status colours and their light-mode surfaces, used through `FitTone`.
  static const success = Color(0xFF248A57);
  static const statusActiveContainer = Color(0xFFE9F7EF);
  static const warning = Color(0xFFD48700);
  static const statusPendingContainer = Color(0xFFFFF5DB);
  static const error = Color(0xFFD94B4B);
  static const statusInactiveContainer = Color(0xFFFFECEC);
}

/// The one FitNep theme, in light and dark mode, for every role and for both
/// platforms. It styles the Material controls, so screens use them without
/// their own `styleFrom`, colours or shapes.
abstract final class AppTheme {
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  static ({Color teal, Color amber, Color coral}) followUpStatusColors(
    Brightness brightness,
  ) => brightness == Brightness.dark
      ? (
          teal: const Color(0xFF70DFCF),
          amber: const Color(0xFFFFCE82),
          coral: const Color(0xFFFFAAA0),
        )
      : (
          teal: const Color(0xFF00685F),
          amber: const Color(0xFF925000),
          coral: const Color(0xFFB62D39),
        );

  static OutlineInputBorder fieldBorder(
    Color color, {
    double width = 1,
    BorderRadius borderRadius = AppRadius.field,
  }) => OutlineInputBorder(
    borderRadius: borderRadius,
    borderSide: BorderSide(color: color, width: width),
  );

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: brightness,
        ).copyWith(
          primary: isLight ? AppColors.primary : AppColors.darkPrimary,
          onPrimary: isLight ? Colors.white : const Color(0xFF122B20),
          primaryContainer: isLight
              ? AppColors.primaryContainer
              : AppColors.darkPrimaryContainer,
          onPrimaryContainer: isLight
              ? AppColors.textPrimary
              : const Color(0xFFE0F4E9),
          secondary: isLight
              ? const Color(0xFF6041BA)
              : const Color(0xFFC7B6FF),
          onSecondary: isLight ? Colors.white : const Color(0xFF281551),
          secondaryContainer: isLight
              ? const Color(0xFFEFEAFF)
              : const Color(0xFF352D50),
          onSecondaryContainer: isLight
              ? AppColors.textPrimary
              : const Color(0xFFEDE6FF),
          tertiary: isLight ? const Color(0xFF165D9C) : const Color(0xFF9CCBFF),
          onTertiary: isLight ? Colors.white : const Color(0xFF102F50),
          tertiaryContainer: isLight
              ? const Color(0xFFE4F1FF)
              : const Color(0xFF19364F),
          onTertiaryContainer: isLight
              ? const Color(0xFF154D80)
              : const Color(0xFFCBE6FF),
          surface: isLight ? AppColors.surface : AppColors.darkBackground,
          onSurface: isLight ? AppColors.textPrimary : const Color(0xFFF1F5EF),
          onSurfaceVariant: isLight
              ? AppColors.textSecondary
              : const Color(0xFFC5D2C9),
          surfaceContainerLowest: isLight
              ? const Color(0xFFFFFEF9)
              : const Color(0xFF0E1713),
          surfaceContainerLow: isLight
              ? const Color(0xFFF4F4EB)
              : const Color(0xFF192C25),
          surfaceContainer: isLight
              ? const Color(0xFFF0F1E7)
              : const Color(0xFF21342C),
          surfaceContainerHigh: isLight
              ? const Color(0xFFEDF0E4)
              : const Color(0xFF293E34),
          surfaceContainerHighest: isLight
              ? AppColors.surfaceVariant
              : const Color(0xFF30463B),
          outline: isLight ? AppColors.fieldBorder : const Color(0xFF899E92),
          outlineVariant: isLight ? AppColors.divider : const Color(0xFF3C5348),
          inverseSurface: isLight
              ? const Color(0xFF30382A)
              : const Color(0xFFE5F2E8),
          onInverseSurface: isLight
              ? const Color(0xFFF1F2E8)
              : const Color(0xFF213029),
          inversePrimary: isLight ? AppColors.darkPrimary : AppColors.primary,
          surfaceTint: isLight ? AppColors.primary : AppColors.darkPrimary,
          error: isLight ? const Color(0xFFB3262F) : const Color(0xFFFFB4AB),
        );
    final background = isLight ? AppColors.background : scheme.surface;
    final fieldSurface = scheme.surfaceContainerLow;
    final focusedFieldSurface = Color.alphaBlend(
      scheme.secondary.withValues(alpha: isLight ? .10 : .12),
      fieldSurface,
    );
    final pressedTint = scheme.primary.withValues(alpha: .14);
    final focusTint = scheme.primary.withValues(alpha: .12);
    final hoverTint = scheme.primary.withValues(alpha: .06);
    final surfaceOverlay = WidgetStateProperty<Color?>.fromMap({
      WidgetState.disabled: null,
      WidgetState.pressed: pressedTint,
      WidgetState.focused: focusTint,
      WidgetState.hovered: hoverTint,
      WidgetState.any: null,
    });
    final filledOverlay = WidgetStateProperty<Color?>.fromMap({
      WidgetState.disabled: null,
      WidgetState.pressed: scheme.onPrimary.withValues(alpha: .14),
      WidgetState.focused: scheme.onPrimary.withValues(alpha: .12),
      WidgetState.hovered: scheme.onPrimary.withValues(alpha: .06),
      WidgetState.any: null,
    });
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: background,
    );
    final text = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final textTheme = text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        height: 1.2,
        letterSpacing: -0.5,
      ),
      headlineMedium: text.headlineMedium?.copyWith(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
      headlineSmall: text.headlineSmall?.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 19,
        letterSpacing: -0.35,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: text.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 16, height: 1.5),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 15, height: 1.45),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 12,
        height: 1.5,
        color: scheme.onSurfaceVariant,
      ),
    );
    // App bars and dialogs share one title style.
    final pageTitle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 20,
      fontWeight: FontWeight.w700,
      color: scheme.onSurface,
    );
    const menuShape = RoundedRectangleBorder(borderRadius: AppRadius.large);
    const dialogShape = RoundedRectangleBorder(borderRadius: AppRadius.card);
    final action = isLight ? const Color(0xff086650) : AppColors.darkPrimary;
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, AppSizes.button)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.md,
        ),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: AppRadius.compactField),
      ),
      animationDuration: AppMotion.fast,
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    OutlineInputBorder border(Color color, [double width = 1]) =>
        fieldBorder(color, width: width);
    return base.copyWith(
      // Ink responses also cover tappable cards, list rows and chips.
      splashColor: pressedTint,
      highlightColor: scheme.primary.withValues(alpha: .05),
      focusColor: focusTint,
      hoverColor: hoverTint,
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...base.pageTransitionsTheme.builders,
          TargetPlatform.android: const _FitNepPageTransitions(),
        },
      ),
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: pageTitle,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
          statusBarBrightness: brightness,
          systemNavigationBarColor: background,
          systemNavigationBarIconBrightness: isLight
              ? Brightness.dark
              : Brightness.light,
        ),
      ),
      cardTheme: CardThemeData(
        color: isLight ? scheme.surface : scheme.surfaceContainerLow,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.card,
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: WidgetStateColor.resolveWith(
          (states) =>
              !states.contains(WidgetState.disabled) &&
                  states.contains(WidgetState.focused)
              ? focusedFieldSurface
              : fieldSurface,
        ),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith(
          (states) => TextStyle(
            fontWeight: FontWeight.w700,
            color: states.contains(WidgetState.error)
                ? scheme.error
                : states.contains(WidgetState.focused)
                ? scheme.secondary
                : scheme.onSurfaceVariant,
          ),
        ),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 16),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: border(scheme.outline),
        enabledBorder: border(scheme.outline),
        focusedBorder: border(scheme.secondary, 2),
        errorBorder: border(scheme.error),
        focusedErrorBorder: border(scheme.error, 2),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: buttonStyle.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? null : action,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? null : scheme.onPrimary,
          ),
          overlayColor: filledOverlay,
        ),
      ),
      // FitNep screens use `FilledButton`. An `ElevatedButton` from a merged
      // contribution looks the same until it is replaced.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: buttonStyle.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.12)
                : action,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.38)
                : scheme.onPrimary,
          ),
          elevation: const WidgetStatePropertyAll(0),
          overlayColor: filledOverlay,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled) ? null : action,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          overlayColor: surfaceOverlay,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size.square(AppSizes.tapTarget),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ).copyWith(overlayColor: surfaceOverlay),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(overlayColor: surfaceOverlay),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHighest,
        selectedColor: scheme.secondaryContainer,
        // A chosen chip differs by more than its fill.
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? scheme.secondary
                : scheme.outlineVariant,
          ),
        ),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.medium),
      ),
      checkboxTheme: const CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.bar),
      ),
      // The selected segment uses the same colour as selected chips and tabs.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.secondaryContainer
                : null,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurface,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          overlayColor: surfaceOverlay,
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.primary,
        textColor: scheme.onPrimary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainer,
        shape: menuShape,
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(overlayColor: surfaceOverlay),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
          shape: const WidgetStatePropertyAll(menuShape),
        ),
      ),
      // Expanded tiles sit inside cards, so they draw no lines of their own.
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        shape: dialogShape,
        titleTextStyle: pageTitle,
        // Leaves room for the content on a 320 px phone.
        insetPadding: const EdgeInsets.all(AppSpacing.xxl),
      ),
      datePickerTheme: const DatePickerThemeData(shape: dialogShape),
      timePickerTheme: const TimePickerThemeData(shape: dialogShape),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        clipBehavior: Clip.antiAlias,
        dragHandleColor: scheme.outlineVariant,
      ),
      listTileTheme: ListTileThemeData(
        textColor: scheme.onSurface,
        iconColor: scheme.onSurfaceVariant,
        selectedColor: scheme.primary,
        selectedTileColor: scheme.tertiaryContainer,
        // Smaller than the 16 px title, so a row reads title first.
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          color: scheme.onSurfaceVariant,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.medium),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        borderRadius: AppRadius.bar,
      ),
      iconTheme: IconThemeData(
        color: scheme.onSurfaceVariant,
        size: AppSizes.icon,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        splashColor: filledOverlay.resolve({WidgetState.pressed}),
        focusColor: filledOverlay.resolve({WidgetState.focused}),
        hoverColor: filledOverlay.resolve({WidgetState.hovered}),
        shape: const StadiumBorder(),
        extendedTextStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FitNepPageTransitions extends PageTransitionsBuilder {
  const _FitNepPageTransitions();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      transitionType: SharedAxisTransitionType.horizontal,
      fillColor: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    );
  }
}
