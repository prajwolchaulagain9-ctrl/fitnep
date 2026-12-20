import 'package:flutter/material.dart';

import '../../view/theme/app_tokens.dart';

/// One band of a [RangeScaleBar], e.g. "Healthy" from 18.5 to 25.
class RangeBand {
  const RangeBand({
    required this.label,
    required this.start,
    required this.end,
    required this.color,
  });

  final String label;
  final double start;
  final double end;
  final Color color;
}

/// A segmented scale with a marker at [value], e.g. the BMI range bar.
/// Bands must be contiguous and in ascending order.
class RangeScaleBar extends StatelessWidget {
  const RangeScaleBar({
    required this.bands,
    required this.value,
    required this.semanticLabel,
    super.key,
  });

  final List<RangeBand> bands;
  final double value;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (bands.isEmpty) return const SizedBox.shrink();
    final min = bands.first.start;
    final max = bands.last.end;
    final position = ((value - min) / (max - min)).clamp(0.0, 1.0);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return SizedBox(
                height: 22,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.centerLeft,
                  children: [
                    ClipRRect(
                      borderRadius: AppRadius.bar,
                      child: Row(
                        children: [
                          for (final band in bands)
                            Expanded(
                              flex: ((band.end - band.start) * 100)
                                  .round()
                                  .clamp(1, 1 << 30),
                              child: Container(height: 8, color: band.color),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: (width * position - 11).clamp(0.0, width - 22),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.onSurface,
                            width: 3,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final band in bands)
                Expanded(
                  flex: ((band.end - band.start) * 100).round().clamp(
                    1,
                    1 << 30,
                  ),
                  child: Text(
                    band.label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
