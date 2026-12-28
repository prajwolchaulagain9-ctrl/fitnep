import 'dart:async';

import 'package:flutter/material.dart';

import 'app_page.dart';
import 'fitnep_wordmark.dart';

class AppStartupView extends StatefulWidget {
  const AppStartupView({super.key, this.onRetry, this.recoveryAction});

  /// After this long, explain that the hosted server may be waking up.
  static const slowStartAfter = Duration(seconds: 8);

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
          Center(child: FitNepWordmark(width: 180, animate: onRetry == null)),
          const SizedBox(height: 32),
          if (onRetry == null) ...[
            Semantics(
              label: 'Opening FitNep',
              child: const Center(
                child: SizedBox(width: 120, child: LinearProgressIndicator()),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              FitNepWordmark.tagline,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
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
