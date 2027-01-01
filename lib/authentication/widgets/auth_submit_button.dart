import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fit_spinner.dart';
import '../../shared/widgets/motion_entrance.dart';
import '../../shared/widgets/motion_press.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/app_tokens.dart';

class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    required this.label,
    required this.onPressed,
    required this.loadingLabel,
    this.loading = false,
    super.key,
  });

  final String label;
  final String loadingLabel;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.preLoginProgressTheme(context);
    final style = theme.filledButtonTheme.style;
    final enabled = !loading && onPressed != null;
    return MotionPress(
      enabled: enabled,
      child: FilledButton(
        onPressed: enabled ? onPressed : null,
        style: loading
            ? ButtonStyle(
                animationDuration: Duration.zero,
                backgroundColor: WidgetStatePropertyAll(
                  style?.backgroundColor?.resolve({}) ??
                      theme.colorScheme.primary,
                ),
                foregroundColor: WidgetStatePropertyAll(
                  style?.foregroundColor?.resolve({}) ??
                      theme.colorScheme.onPrimary,
                ),
              )
            : null,
        child: AuthButtonLabel(
          label: label,
          loadingLabel: loadingLabel,
          loading: loading,
        ),
      ),
    );
  }
}

class AuthButtonLabel extends StatelessWidget {
  const AuthButtonLabel({
    required this.label,
    required this.loadingLabel,
    required this.loading,
    this.idleIcon,
    this.spinnerSize = AppSizes.iconSmall,
    super.key,
  });

  final String label;
  final String loadingLabel;
  final bool loading;
  final Widget? idleIcon;
  final double spinnerSize;

  @override
  Widget build(BuildContext context) {
    final textStyle = DefaultTextStyle.of(context);
    final current = loading ? loadingLabel : label;
    return Stack(
      alignment: Alignment.center,
      children: [
        // Measure the alternate content without mounting another indicator.
        ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: _withIcon(
              RichText(
                text: TextSpan(
                  text: loading ? label : loadingLabel,
                  style: textStyle.style,
                ),
                textAlign: TextAlign.center,
                textScaler: MediaQuery.textScalerOf(context),
              ),
              !loading || idleIcon != null
                  ? SizedBox.square(dimension: spinnerSize)
                  : null,
              pending: !loading,
            ),
          ),
        ),
        Semantics(
          liveRegion: loading,
          label: current,
          excludeSemantics: true,
          child: MotionEntrance(
            key: ValueKey(current),
            duration: AppMotion.fast,
            offset: Offset.zero,
            startOpacity: loading ? .92 : .7,
            child: _withIcon(
              Text(current, textAlign: TextAlign.center),
              loading
                  ? FitSpinner(size: spinnerSize, color: textStyle.style.color)
                  : idleIcon,
              pending: loading,
            ),
          ),
        ),
      ],
    );
  }

  Widget _withIcon(Widget text, Widget? icon, {required bool pending}) {
    if (icon == null) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: pending ? AppSpacing.compactInset : AppSpacing.sm,
      children: [
        icon,
        Flexible(child: text),
      ],
    );
  }
}
