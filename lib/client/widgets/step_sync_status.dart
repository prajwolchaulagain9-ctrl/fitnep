import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/friendly_error.dart';
import '../../shared/formats.dart';
import '../../shared/nepal_time.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../data/health_connection_store.dart';
import '../providers/client_health_data.dart';
import '../providers/step_upload.dart';

// Read again after returning from the background or completing an upload.
final _lastSync = FutureProvider.autoDispose.family<DateTime?, String>((
  ref,
  uid,
) {
  ref.watch(healthDataRecordsProvider);
  ref.watch(stepUploadProvider);
  return ref.watch(healthConnectionStoreProvider).lastStepSync(uid);
});

class StepSyncStatus extends ConsumerWidget {
  const StepSyncStatus({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(healthDataOwnerProvider);
    if (uid == null) return const SizedBox.shrink();
    final upload = ref.watch(stepUploadProvider);
    final last = ref.watch(_lastSync(uid)).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (upload is StepUploadFailed) ...[
          const SizedBox(height: AppSpacing.md),
          FitInlineError(
            title: 'Steps not saved yet',
            message: friendlyErrorMessage(
              upload.error,
              action: 'save your steps',
            ),
            onRetry: () => ref.invalidate(healthDataRecordsProvider),
          ),
        ],
        if (upload is StepUploadSaving || last != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            upload is StepUploadSaving
                ? 'Saving steps…'
                : 'Last step sync on this phone · ${formatDateTime(nepalWallClock(last!))} NPT',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}
