import 'package:flutter/foundation.dart';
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

  // Linen & Olive (light) and Charcoal & Soft Pastels (dark). A value
  // belongs to one mode only, so one mode can change without the other.
  static const primary = Color(0xFF52613B);
  static const onPrimary = Color(0xFFF9FAF3);
  static const darkPrimary = Color(0xFF83C9A5);
  static const primaryContainer = Color(0xFFE9EDDC);
  static const darkOnPrimary = Color(0xFF10261A);

  /// Filled buttons in dark mode: calmer than [darkPrimary] on a large area.
  static const darkFilledButton = Color(0xFF6FB591);

  /// The selected tab, chip or period in dark mode, and tinted brand surfaces:
  /// charcoal with a hint of sage.
  static const darkSelectedFill = Color(0xFF25302C);
  static const darkSelectedForeground = Color(0xFF9BD7B8);

  /// The light green on dark fills in light mode: the action of a snack bar and
  /// the count on the selected tab.
  static const inversePrimary = Color(0xFFB1C5B5);

  /// Accent for large graphics such as rings and charts: blue in light mode,
  /// so a trend stands apart from the olive buttons.
  static const accent = chartInfo;
  static const darkAccent = Color(0xFF83C9A5);

  /// Light mode chart segments: the success, info, warning and review colours,
  /// brighter than their text versions. Dark mode uses the text versions.
  static const chartSuccess = Color(0xFF3E8A5E);
  static const chartInfo = Color(0xFF4A7FCB);
  static const chartWarning = Color(0xFFBF7D1A);
  static const chartReview = Color(0xFF8669C9);

  // Keep the native launcher artwork in sync when changing these colors.
  static const logoBackground = primaryContainer;
  static const logoForeground = primary;
  static const darkLogoBackground = darkSelectedFill;
  static const darkLogoForeground = darkPrimary;

  // Backgrounds and text
  static const background = Color(0xFFF5F5EC);
  static const darkBackground = Color(0xFF0B0C0F);
  static const surface = Color(0xFFFBFAF5);
  static const darkCard = Color(0xFF17191E);

  /// Headers, panels inside a card, fields and menus in dark mode.
  static const darkFeatured = Color(0xFF22252C);

  /// Field and button outlines in dark mode. [darkDivider] is too faint for a
  /// control.
  static const darkOutline = Color(0xFF848A96);
  static const divider = Color(0xFFDADDCF);
  static const darkDivider = Color(0xFF2E323A);

  /// The edge of a card in dark mode, a little clearer than [darkDivider].
  static const darkCardBorder = Color(0xFF313540);
  static const textPrimary = Color(0xFF242A20);
  static const textSecondary = Color(0xFF565F52);
  static const darkTextPrimary = Color(0xFFE9EAEE);
  static const darkTextSecondary = Color(0xFFA6ABB6);

  /// Soft top-to-bottom wash used behind headers and hero sections. Dark mode
  /// uses the plain [darkFeatured] surface.
  static const heroGradientStart = primaryContainer;
  static const heroGradientEnd = Color(0xFFF1F2E7);

  // Purple for diet plans and reviews, blue for information. Light mode puts
  // a dark shade on a soft pastel of the same colour.
  static const review = Color(0xFF674D9A);
  static const reviewContainer = Color(0xFFEBE4FA);
  static const info = Color(0xFF2F5C94);
  static const infoContainer = Color(0xFFE0EBFC);
  static const darkReview = Color(0xFFB9A2ED);
  static const darkReviewContainer = Color(0xFF272338);
  static const darkInfo = Color(0xFF91B9F5);
  static const darkInfoContainer = Color(0xFF1D2634);

  /// Accents for topics without a status, such as products and progress. They
  /// never carry a meaning of their own.
  static const pink = Color(0xFF93386A);
  static const pinkContainer = Color(0xFFFBE5EF);
  static const cyan = Color(0xFF1F626C);
  static const cyanContainer = Color(0xFFDCF1F3);
  static const darkPink = Color(0xFFE9A0C1);
  static const darkPinkContainer = Color(0xFF33242C);
  static const darkCyan = Color(0xFF83CDD5);
  static const darkCyanContainer = Color(0xFF1B2C30);

  static const success = Color(0xFF276744);
  static const darkSuccess = Color(0xFF83C9A5);
  static const statusActiveContainer = Color(0xFFDDF0E5);
  static const darkStatusActiveContainer = Color(0xFF1D2B25);
  static const warning = Color(0xFF7A5212);
  static const darkWarning = Color(0xFFEBC875);
  static const statusPendingContainer = Color(0xFFFAEECB);
  static const darkStatusPendingContainer = Color(0xFF312A1B);
  static const error = Color(0xFF8E303C);
  static const darkError = Color(0xFFF2A0A6);
  static const statusInactiveContainer = Color(0xFFF9E8E8);
  static const darkStatusInactiveContainer = Color(0xFF352327);
}

/// The one FitNep theme, in light and dark mode, for every role and for both
/// platforms. It styles the Material controls, so screens use them without
/// their own `styleFrom`, colours or shapes.
abstract final class AppTheme {
  static final _themes = <(Brightness, TargetPlatform), ThemeData>{};

  static ThemeData get light => _forBrightness(Brightness.light);
  static ThemeData get dark => _forBrightness(Brightness.dark);

  static ThemeData _forBrightness(Brightness brightness) => _themes.putIfAbsent(
    (brightness, defaultTargetPlatform),
    () => _build(brightness),
  );

  /// The selected bottom tab: the brand green with white content in light mode,
  /// deep sage with sage content in dark mode. The badge is a count on that
  /// tab.
  static ({Color fill, Color foreground, Color badge, Color badgeText})
  selectedTab(Brightness brightness) => switch (brightness) {
    Brightness.light => (
      fill: AppColors.primary,
      foreground: AppColors.onPrimary,
      badge: AppColors.inversePrimary,
      badgeText: AppColors.textPrimary,
    ),
    Brightness.dark => (
      fill: AppColors.darkSelectedFill,
      foreground: AppColors.darkSelectedForeground,
      badge: AppColors.darkSelectedForeground,
      badgeText: AppColors.darkOnPrimary,
    ),
  };

  /// The background of a filled button. Its text is [ColorScheme.onPrimary].
  static Color filledButton(ColorScheme scheme) =>
      scheme.brightness == Brightness.light
      ? scheme.primary
      : AppColors.darkFilledButton;

  // Keep the foreground and surface paired while the rest of the theme animates.
  static ThemeData preLoginProgressTheme(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.extension<PreLoginPalette>() == null) return theme;
    return theme.brightness == Brightness.dark ? dark : light;
  }

  static OutlineInputBorder fieldBorder(
    Color color, {
    double width = 1,
    BorderRadius borderRadius = AppRadius.field,
  }) => OutlineInputBorder(
    borderRadius: borderRadius,
    borderSide: BorderSide(color: color, width: width),
  );

  /// The single editable control sits on top of the six painted code cells.
  static const verificationCodeInput = InputDecoration(
    filled: false,
    isDense: true,
    counterText: '',
    contentPadding: EdgeInsets.zero,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
  );

  static TextStyle verificationDigitText(BuildContext context) {
    final theme = Theme.of(context);
    final size = theme.textTheme.headlineMedium!.fontSize!;
    return theme.textTheme.titleLarge!.copyWith(
      fontSize: MediaQuery.textScalerOf(context).scale(size).clamp(size, 44.0),
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
      letterSpacing: 0,
      color: theme.colorScheme.onSurface,
    );
  }

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: brightness,
        ).copyWith(
          primary: isLight ? AppColors.primary : AppColors.darkPrimary,
          onPrimary: isLight ? AppColors.onPrimary : AppColors.darkOnPrimary,
          primaryContainer: isLight
              ? AppColors.primaryContainer
              : AppColors.darkSelectedFill,
          onPrimaryContainer: isLight
              ? AppColors.textPrimary
              : AppColors.darkTextPrimary,
          secondary: isLight ? AppColors.review : AppColors.darkReview,
          onSecondary: isLight ? Colors.white : const Color(0xFF281F3B),
          secondaryContainer: isLight
              ? AppColors.reviewContainer
              : AppColors.darkReviewContainer,
          onSecondaryContainer: isLight
              ? AppColors.review
              : AppColors.darkReview,
          tertiary: isLight ? AppColors.info : AppColors.darkInfo,
          onTertiary: isLight ? Colors.white : const Color(0xFF14283B),
          tertiaryContainer: isLight
              ? AppColors.infoContainer
              : AppColors.darkInfoContainer,
          onTertiaryContainer: isLight ? AppColors.info : AppColors.darkInfo,
          surface: isLight ? AppColors.surface : AppColors.darkBackground,
          onSurface: isLight
              ? AppColors.textPrimary
              : AppColors.darkTextPrimary,
          onSurfaceVariant: isLight
              ? AppColors.textSecondary
              : AppColors.darkTextSecondary,
          surfaceContainerLowest: isLight
              ? const Color(0xFFFFFEF9)
              : AppColors.darkBackground,
          surfaceContainerLow: isLight
              ? AppColors.background
              : AppColors.darkCard,
          surfaceContainer: isLight
              ? const Color(0xFFF0F1E8)
              : AppColors.darkFeatured,
          surfaceContainerHigh: isLight
              ? const Color(0xFFEDF0E4)
              : AppColors.darkFeatured,
          surfaceContainerHighest: isLight
              ? const Color(0xFFE8EDDF)
              : AppColors.darkDivider,
          outline: isLight ? const Color(0xFF7A8272) : AppColors.darkOutline,
          outlineVariant: isLight ? AppColors.divider : AppColors.darkDivider,
          // Snack bars: a raised charcoal surface in dark mode.
          inverseSurface: isLight
              ? const Color(0xFF30382A)
              : AppColors.darkDivider,
          onInverseSurface: isLight
              ? const Color(0xFFF1F2E8)
              : AppColors.darkTextPrimary,
          inversePrimary: isLight
              ? AppColors.inversePrimary
              : AppColors.darkPrimary,
          surfaceTint: isLight ? AppColors.primary : AppColors.darkPrimary,
          error: isLight ? AppColors.error : AppColors.darkError,
          errorContainer: isLight
              ? AppColors.statusInactiveContainer
              : AppColors.darkStatusInactiveContainer,
          onErrorContainer: isLight ? AppColors.error : AppColors.darkError,
        );
    final background = isLight ? AppColors.background : scheme.surface;
    final cardSurface = isLight ? scheme.surface : scheme.surfaceContainerLow;
    // Chosen chips and segments, and list rows in dark mode, where purple and
    // blue stay category colours.
    final selectedFill = isLight
        ? scheme.secondaryContainer
        : AppColors.darkSelectedFill;
    final selectedForeground = isLight
        ? scheme.onSecondaryContainer
        : AppColors.darkSelectedForeground;
    final fieldSurface = scheme.surfaceContainer;
    final focusedFieldSurface = isLight
        ? const Color(0xFFE8EDDF)
        : scheme.surfaceContainerHighest;
    final fieldForeground = WidgetStateColor.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return scheme.onSurface.withValues(alpha: .38);
      }
      if (states.contains(WidgetState.error)) return scheme.error;
      if (states.contains(WidgetState.focused)) return scheme.primary;
      return scheme.onSurfaceVariant;
    });
    final pressedTint = scheme.primary.withValues(alpha: isLight ? .14 : .10);
    final focusTint = scheme.primary.withValues(alpha: .12);
    final hoverTint = scheme.primary.withValues(alpha: .06);
    final surfaceOverlay = WidgetStateProperty<Color?>.fromMap({
      WidgetState.disabled: null,
      WidgetState.pressed: pressedTint,
      WidgetState.focused: focusTint,
      WidgetState.hovered: hoverTint,
      WidgetState.any: null,
    });
    final filledButtonColor = filledButton(scheme);
    final filledOverlay = WidgetStateProperty<Color?>.fromMap({
      WidgetState.disabled: null,
      WidgetState.pressed: scheme.onPrimary.withValues(
        alpha: isLight ? .14 : .10,
      ),
      WidgetState.focused: scheme.onPrimary.withValues(alpha: .12),
      WidgetState.hovered: scheme.onPrimary.withValues(alpha: .06),
      WidgetState.any: null,
    });
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: background,
      // Dropdown menus: the same surface as the other menus in dark mode.
      canvasColor: isLight ? scheme.surface : scheme.surfaceContainer,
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
      extensions: [
        PreLoginPalette(
          night: isLight ? 0 : 1,
          field: fieldSurface,
          focusedField: focusedFieldSurface,
        ),
      ],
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
        color: cardSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.card,
          side: BorderSide(
            color: isLight ? scheme.outlineVariant : AppColors.darkCardBorder,
          ),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: scheme.primary,
        selectionColor: scheme.primary.withValues(alpha: isLight ? .22 : .24),
        selectionHandleColor: scheme.primary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        hoverColor: hoverTint,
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
            color: fieldForeground.resolve(states),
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
        focusedBorder: border(scheme.primary, 2),
        errorBorder: border(scheme.error),
        focusedErrorBorder: border(scheme.error, 2),
        prefixIconColor: fieldForeground,
        suffixIconColor: fieldForeground,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: buttonStyle.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : filledButtonColor,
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
                : filledButtonColor,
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
            (states) =>
                states.contains(WidgetState.disabled) ? null : scheme.primary,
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
        selectedColor: selectedFill,
        // Light mode keeps Material's own label and tick colours, which follow
        // the secondary container.
        checkmarkColor: isLight ? null : selectedForeground,
        labelStyle: isLight
            ? null
            : textTheme.labelLarge?.copyWith(
                color: WidgetStateColor.resolveWith(
                  (states) => states.contains(WidgetState.disabled)
                      ? scheme.onSurface
                      : states.contains(WidgetState.selected)
                      ? selectedForeground
                      : scheme.onSurfaceVariant,
                ),
              ),
        // A chosen chip differs by more than its fill.
        side: WidgetStateBorderSide.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.selected)
                ? selectedForeground
                : scheme.outlineVariant,
          ),
        ),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.medium),
      ),
      checkboxTheme: const CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: AppRadius.bar),
      ),
      // Segmented options and chips share the same selection colours.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? selectedFill : null,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : states.contains(WidgetState.selected)
                ? selectedForeground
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
        backgroundColor: cardSurface,
        shape: dialogShape,
        titleTextStyle: pageTitle,
        // Leaves room for the content on a 320 px phone.
        insetPadding: const EdgeInsets.all(AppSpacing.xxl),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: cardSurface,
        shape: dialogShape,
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: cardSurface,
        shape: dialogShape,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardSurface,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        clipBehavior: Clip.antiAlias,
        dragHandleColor: isLight ? scheme.outlineVariant : scheme.outline,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        selectedColor: scheme.primary,
        selectedTileColor: isLight ? scheme.tertiaryContainer : selectedFill,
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
        color: isLight ? AppColors.chartSuccess : scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        borderRadius: AppRadius.bar,
      ),
      iconTheme: IconThemeData(
        color: scheme.onSurfaceVariant,
        size: AppSizes.icon,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: filledButtonColor,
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

class PreLoginPalette extends ThemeExtension<PreLoginPalette> {
  const PreLoginPalette({
    required this.night,
    required this.field,
    required this.focusedField,
  });

  final double night;
  final Color field;
  final Color focusedField;

  static double nightOf(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<PreLoginPalette>()?.night ??
        (theme.brightness == Brightness.dark ? 1 : 0);
  }

  @override
  PreLoginPalette copyWith({
    double? night,
    Color? field,
    Color? focusedField,
  }) => PreLoginPalette(
    night: night ?? this.night,
    field: field ?? this.field,
    focusedField: focusedField ?? this.focusedField,
  );

  @override
  PreLoginPalette lerp(PreLoginPalette? other, double t) {
    if (other == null) return this;
    return PreLoginPalette(
      night: night + (other.night - night) * t,
      field: Color.lerp(field, other.field, t)!,
      focusedField: Color.lerp(focusedField, other.focusedField, t)!,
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
