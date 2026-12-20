import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// A client's recorded weights, newest first, for the dietitian who is
/// preparing their plan.
class FifteenDayWeightHistory extends ConsumerWidget {
  const FifteenDayWeightHistory({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = clientWeightHistoryProvider(clientId);
    return ref
        .watch(history)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const LinearProgressIndicator(),
          error: (error, _) => FitInlineError(
            message: friendlyErrorMessage(error, action: 'load weight history'),
            onRetry: () =>
                ref.invalidate(clientMeasurementHistoryProvider(clientId)),
          ),
          data: (entries) {
            if (entries.isEmpty) return const Text('No weights recorded yet.');
            final weight = NumberFormat('0.##');
            return Column(
              children: [
                for (final entry in entries.reversed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${weight.format(entry.weightKg)} kg'),
                    subtitle: Text(
                      formatDate(nepalWallClock(entry.recordedAt)),
                    ),
                  ),
              ],
            );
          },
        );
  }
}
