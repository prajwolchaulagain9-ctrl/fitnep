import 'package:flutter/material.dart';

import 'fit_card.dart';
import 'fit_tone.dart';
import 'icon_badge.dart';

/// A card that opens another page: an icon, a title, one line about it and a
/// chevron. Used for the tools and shortcuts on every role's Home. Several
/// related rows in one card are a `FitSettingsGroup` instead.
class FitActionCard extends StatelessWidget {
  const FitActionCard({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final FitTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => FitCard(
    padding: EdgeInsets.zero,
    child: ListTile(
      minTileHeight: 72,
      leading: IconBadge(icon: icon, tone: tone),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}
