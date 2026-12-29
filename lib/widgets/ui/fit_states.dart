import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_spinner.dart';
import 'fit_tone.dart';
import 'icon_badge.dart';

/// A centred progress indicator with an optional label, used while a page,
/// card or section loads its data. A busy button uses `FitSpinner`.
class FitLoadingState extends StatelessWidget {
  const FitLoadingState({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        liveRegion: true,
        label: label ?? 'Loading',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FitSpinner(size: AppSizes.badgeCompact),
              if (label != null) ...[
                const SizedBox(height: AppSpacing.lg),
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

/// A friendly "nothing here yet" message with an optional action. Also used
/// for a feature that is locked or coming soon, with a matching [icon].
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
      badge: IconBadge(
        icon: icon,
        tone: FitTone.neutral,
        size: AppSizes.badgeLarge,
      ),
      title: title,
      message: message,
      action: action,
    );
  }
}

/// A whole page or section that could not be shown, with a manual "Try
/// again" button. Pass a message that is safe to show (see
/// `friendlyErrorMessage`). A failed part of a page uses [FitInlineError].
class FitErrorState extends StatelessWidget {
  const FitErrorState({
    super.key,
    required this.message,
    this.title = 'Something went wrong',
    this.onRetry,
    this.onBack,
    this.retryLabel = 'Try again',
    this.icon = Icons.error_outline_rounded,
  });

  /// The user is signed in but may not open this page. Hiding a page is
  /// never the only protection: the route and the server check it as well.
  const FitErrorState.noAccess({
    super.key,
    this.title = 'Access denied',
    this.message = 'You do not have permission to access this feature.',
  }) : icon = Icons.lock_outline_rounded,
       onRetry = null,
       onBack = null,
       retryLabel = 'Try again';

  final String title;
  final String message;
  final VoidCallback? onRetry;

  /// Adds a "Go back" button, for a page that may never load again (a
  /// deleted record, for example).
  final VoidCallback? onBack;
  final String retryLabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return _StateLayout(
      badge: IconBadge(
        icon: icon,
        tone: FitTone.danger,
        size: AppSizes.badgeLarge,
      ),
      title: title,
      message: message,
      liveRegion: true,
      action: onRetry == null && onBack == null
          ? null
          : Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.center,
              children: [
                if (onBack != null)
                  OutlinedButton.icon(
                    key: const Key('fit_error_back'),
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Go back'),
                  ),
                if (onRetry != null)
                  FilledButton.icon(
                    key: const Key('fit_error_retry'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(retryLabel),
                  ),
              ],
            ),
    );
  }
}

/// A part of a page that could not be loaded, shown in place of its content
/// (usually inside a `FitCard`), with an optional "Try again". The rest of
/// the page stays usable.
class FitInlineError extends StatelessWidget {
  const FitInlineError({
    required this.message,
    this.title,
    this.onRetry,
    this.retryKey,
    super.key,
  });

  final String? title;
  final String message;
  final VoidCallback? onRetry;
  final Key? retryKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final title?) ...[
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
          ],
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              key: retryKey,
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ],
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
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppLayout.messageWidth),
      child: Semantics(
        liveRegion: liveRegion,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            badge,
            const SizedBox(height: AppSpacing.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: AppSpacing.xl),
              action!,
            ],
          ],
        ),
      ),
    );
    const padding = EdgeInsets.all(AppSpacing.xxl);
    // A state that fills a page scrolls by itself when large text makes it
    // taller than the screen. Inside a list, the list already scrolls.
    final inList = Scrollable.maybeOf(context, axis: Axis.vertical) != null;
    return Center(
      child: inList
          ? Padding(padding: padding, child: content)
          : SingleChildScrollView(padding: padding, child: content),
    );
  }
}
