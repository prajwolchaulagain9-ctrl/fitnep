import 'package:flutter/material.dart';

class TodayFocusCard extends StatelessWidget {
  const TodayFocusCard({
    super.key,
    required this.title,
    required this.summary,
    required this.photo,
    required this.icon,
    this.action,
  });

  final String title;
  final String summary;
  final String photo;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final image = Image.asset(
      photo,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
    );
    final copy = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: colors.primary, size: 22),
          const SizedBox(height: 8),
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            summary,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          ?action,
        ],
      ),
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 280 ||
              MediaQuery.textScalerOf(context).scale(16) > 24) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(aspectRatio: 3, child: image),
                copy,
              ],
            );
          }

          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 5, child: copy),
                Expanded(
                  flex: 3,
                  child: Stack(children: [Positioned.fill(child: image)]),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
