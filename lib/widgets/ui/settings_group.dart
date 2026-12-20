import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_card.dart';
import 'fit_tone.dart';
import 'icon_badge.dart';

/// A titled card that groups related settings rows, as on the account hub.
class FitSettingsGroup extends StatelessWidget {
  const FitSettingsGroup({
    required this.title,
    required this.children,
    this.description,
    super.key,
  });

  /// Where the rows' text starts, after the padding, badge and gap.
  static const _textStart = AppSpacing.lg + AppSizes.badgeSmall + AppSpacing.md;

  final String title;
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleMedium),
          ),
        ),
        if (description != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              description!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        FitCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: _textStart),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One row in a [FitSettingsGroup]: an icon badge, a title, an optional
/// subtitle and either a chevron (when [onTap] is set) or a [trailing]
/// widget. Rows are at least 56 px tall so they are easy to tap.
class FitSettingsTile extends StatelessWidget {
  const FitSettingsTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.trailing,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: IconBadge(icon: icon, tone: tone, size: AppSizes.badgeSmall),
      title: Text(title, style: theme.textTheme.bodyLarge),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing:
          trailing ??
          (onTap == null ? null : const Icon(Icons.chevron_right_rounded)),
      onTap: onTap,
    );
  }
}
