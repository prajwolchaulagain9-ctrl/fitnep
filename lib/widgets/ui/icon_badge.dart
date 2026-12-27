import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';
import 'fit_tone.dart';

/// A tinted icon used in stat tiles, list rows and headers.
class IconBadge extends StatelessWidget {
  const IconBadge({
    required this.icon,
    this.tone = FitTone.brand,
    this.size = AppSizes.badge,
    this.topic,
    super.key,
  });

  final IconData icon;
  final FitTone tone;
  final double size;

  /// Colours the icon by its topic instead of [tone].
  final FitTopic? topic;

  @override
  Widget build(BuildContext context) {
    // Keep explicit status tones intact. Colour recurring shortcuts by topic.
    final topic = this.topic;
    final colors = topic != null
        ? fitTopicColors(context, topic)
        : tone != FitTone.brand
        ? fitToneColors(context, tone)
        : switch (icon) {
            Icons.chat_bubble_outline_rounded ||
            Icons.chat_outlined ||
            Icons.photo_library_outlined ||
            Icons.schedule_rounded ||
            Icons.today_rounded ||
            Icons.event_note_rounded ||
            Icons.groups_2_outlined ||
            Icons.people_alt_outlined => fitToneColors(context, FitTone.info),
            Icons.assignment_outlined ||
            Icons.rate_review_outlined ||
            Icons.bedtime_outlined ||
            Icons.edit_note_rounded ||
            Icons.fact_check_outlined ||
            Icons.library_books_outlined ||
            Icons.inventory_2_outlined ||
            Icons.menu_book_outlined => fitToneColors(context, FitTone.review),
            _ => fitToneColors(context, tone),
          };
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: AppRadius.badgeTile(size),
        ),
        child: Icon(icon, size: size * 0.55, color: colors.foreground),
      ),
    );
  }
}
