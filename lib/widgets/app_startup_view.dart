import 'dart:async';

import 'package:flutter/material.dart';

import '../constants/app_assets.dart';
import '../view/shared/motion_entrance.dart';
import 'app_page.dart';
import 'ui/fitnep_ui.dart';

class AppStartupView extends StatefulWidget {
  const AppStartupView({
    super.key,
    this.loadingLabel = 'Opening FitNep',
    this.onRetry,
    this.recoveryAction,
  });

  /// After this long, explain that the hosted server may be waking up.
  static const slowStartAfter = Duration(seconds: 8);

  final String loadingLabel;
  final VoidCallback? onRetry;
  final Widget? recoveryAction;

  @override
  State<AppStartupView> createState() => _AppStartupViewState();
}

class _AppStartupViewState extends State<AppStartupView> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _startHintTimer();
  }

  @override
  void didUpdateWidget(AppStartupView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onRetry == null) != (widget.onRetry == null)) {
      _startHintTimer();
    }
  }

  void _startHintTimer() {
    _timer?.cancel();
    _slow = false;
    if (widget.onRetry != null) return;
    _timer = Timer(AppStartupView.slowStartAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onRetry = widget.onRetry;
    final recoveryAction = widget.recoveryAction;
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: MotionEntrance(
              duration: AppMotion.medium,
              offset: Offset.zero,
              child: Image.asset(
                AppAssets.transparentWordmark,
                width: 148,
                color: Theme.of(context).colorScheme.primary,
                colorBlendMode: BlendMode.srcIn,
                semanticLabel: 'FitNep',
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xxl),
          if (onRetry == null) ...[
            Center(
              child: Semantics(
                liveRegion: true,
                label: widget.loadingLabel,
                excludeSemantics: true,
                child: const FitSpinner(size: AppSizes.icon),
              ),
            ),
            if (_slow) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  'This is taking longer than usual. The FitNep server may be '
                  'waking up, which can take up to a minute.',
                  key: const Key('startup_slow_hint'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ] else ...[
            Text(
              'We couldn’t connect.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 16),
            const Text(
              'Please check your connection and try again.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
          if (recoveryAction case final action?) ...[
            const SizedBox(height: 12),
            action,
          ],
        ],
      ),
    );
  }
}
