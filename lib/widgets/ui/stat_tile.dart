import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_card.dart';
import 'fit_spinner.dart';
import 'fit_tone.dart';
import 'icon_badge.dart';

/// A dashboard metric: icon, label, prominent value and an optional caption
/// such as a goal ("/ 10,000") or a change ("↓ 0.5 kg").
///
/// Show "—" with a caption such as "Not available" when there is no figure;
/// never a made-up or partial one. While [loading] a small spinner takes the
/// place of the value.
class StatTile extends StatelessWidget {
  const StatTile({
    required this.icon,
    required this.label,
    required this.value,
    this.caption,
    this.tone = FitTone.brand,
    this.loading = false,
    this.captionMaxLines = 1,
    this.detail,
    this.compact = false,
    this.onTap,
    super.key,
  }) : _comingSoon = false;

  /// A figure FitNep does not have yet: no number, badge or destination,
  /// only "Coming soon".
  const StatTile.comingSoon({
    required this.icon,
    required this.label,
    super.key,
  }) : value = 'Coming soon',
       caption = null,
       tone = FitTone.neutral,
       loading = false,
       captionMaxLines = 1,
       detail = null,
       compact = false,
       onTap = null,
       _comingSoon = true;

  final IconData icon;
  final String label;
  final String value;
  final String? caption;
  final FitTone tone;
  final bool loading;

  /// Use 2 for a caption that is a short sentence.
  final int captionMaxLines;

  /// A small progress bar or chart under the caption. Screen readers do not
  /// read it, so [value] and [caption] must say the same.
  final Widget? detail;

  /// Less padding and a smaller icon and value, for cards in a `FitSmartStack`.
  final bool compact;
  final VoidCallback? onTap;
  final bool _comingSoon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final valueStyle =
        (compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)
            ?.copyWith(fontWeight: FontWeight.w700);
    final spokenValue = loading
        ? 'loading'
        : _comingSoon
        ? 'coming soon'
        : value;
    return FitCard(
      onTap: onTap,
      padding: compact ? AppLayout.panelPadding : AppLayout.cardPadding,
      semanticLabel: [label, spokenValue, ?caption].join(', '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconBadge(
            icon: icon,
            tone: tone,
            size: compact ? AppSizes.badgeCompact : AppSizes.badgeSmall,
          ),
          SizedBox(height: compact ? AppSpacing.xs : AppSpacing.md),
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.hairline),
          if (_comingSoon)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xxs,
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: AppSizes.iconSmall,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      value,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                // Keeps the tile's height while the spinner is shown.
                Visibility(
                  visible: !loading,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Text(
                    value,
                    style: valueStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (loading) const FitSpinner(size: AppSpacing.xl),
              ],
            ),
          if (caption != null)
            Text(
              caption!,
              style: theme.textTheme.bodySmall,
              maxLines: captionMaxLines,
              overflow: TextOverflow.ellipsis,
            ),
          if (detail != null) ...[
            SizedBox(height: compact ? AppSpacing.xs : AppSpacing.sm),
            detail!,
          ],
        ],
      ),
    );
  }
}
