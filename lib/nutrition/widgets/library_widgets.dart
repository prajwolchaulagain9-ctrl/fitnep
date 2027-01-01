import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// How much of a dietitian's library is used. Shared by the meal library,
/// the exchange lists and the plan templates.
class LibraryUsageCard extends StatelessWidget {
  const LibraryUsageCard({
    required this.icon,
    required this.title,
    this.subtitle,
    this.fullMessage,
    super.key,
  });

  final IconData icon;

  /// For example "Active: 3 of 200".
  final String title;
  final String? subtitle;

  /// Why nothing can be added; null while there is room.
  final String? fullMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          IconBadge(icon: icon),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                if (subtitle case final subtitle?)
                  Text(subtitle, style: theme.textTheme.bodyMedium),
                if (fullMessage case final message?)
                  Text(message, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One saved meal or exchange list in its library: the name, its labels and
/// what it holds.
class LibraryItemCard extends StatelessWidget {
  const LibraryItemCard({
    required this.title,
    required this.chips,
    required this.caption,
    this.onTap,
    this.trailing,
    super.key,
  });

  final String title;
  final List<Widget> chips;
  final String caption;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.sm,
        children: [
          if (trailing case final action?)
            Row(
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                action,
              ],
            )
          else
            Text(title, style: theme.textTheme.titleMedium),
          _Chips(chips),
          Text(caption, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

/// The name and labels at the top of a saved meal or exchange list.
class LibraryItemHeading extends StatelessWidget {
  const LibraryItemHeading({
    required this.title,
    required this.chips,
    super.key,
  });

  final String title;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AppSpacing.sm,
    children: [
      Text(title, style: Theme.of(context).textTheme.headlineSmall),
      _Chips(chips),
    ],
  );
}

class _Chips extends StatelessWidget {
  const _Chips(this.chips);

  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: chips,
  );
}
