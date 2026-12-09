import 'package:flutter/material.dart';

import 'fit_tone.dart';
import 'icon_badge.dart';

/// A centred progress indicator with an optional label, used while a screen
/// loads its data.
class FitLoadingState extends StatelessWidget {
  const FitLoadingState({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        liveRegion: true,
        label: label ?? 'Loading',
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              if (label != null) ...[
                const SizedBox(height: 16),
                Text(
                  label!,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A friendly "nothing here yet" message with an optional action.
class FitEmptyState extends StatelessWidget {
  const FitEmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return _StateLayout(
      badge: IconBadge(icon: icon, tone: FitTone.neutral, size: 56),
      title: title,
      message: message,
      action: action,
    );
  }
}

/// An error message with a manual "Try again" button. Pass a message that
/// is safe to show (see `friendlyErrorMessage`).
class FitErrorState extends StatelessWidget {
  const FitErrorState({
    super.key,
    required this.message,
    this.title = 'Something went wrong',
    this.onRetry,
    this.retryLabel = 'Try again',
    this.icon = Icons.error_outline_rounded,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return _StateLayout(
      badge: IconBadge(icon: icon, tone: FitTone.danger, size: 56),
      title: title,
      message: message,
      liveRegion: true,
      action: onRetry == null
          ? null
          : FilledButton.icon(
              key: const Key('fit_error_retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(retryLabel),
            ),
    );
  }
}

class _StateLayout extends StatelessWidget {
  const _StateLayout({
    required this.badge,
    required this.title,
    this.message,
    this.action,
    this.liveRegion = false,
  });

  final Widget badge;
  final String title;
  final String? message;
  final Widget? action;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Semantics(
            liveRegion: liveRegion,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                badge,
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                if (message != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    message!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (action != null) ...[const SizedBox(height: 20), action!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
