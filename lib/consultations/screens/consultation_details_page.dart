import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../consultation_controller.dart';
import '../widgets/consultation_details_view.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/data/friendly_error.dart';

/// Opened from a consultation notification. Access is enforced by the backend:
/// clients only see their own consultation and dietitians only assigned ones.
class ConsultationDetailsPage extends ConsumerWidget {
  const ConsultationDetailsPage({required this.consultationId, super.key});

  final String consultationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = consultationProvider(consultationId);
    final state = ref.watch(provider);
    return Scaffold(
      appBar: const FitAppBar(title: 'Consultation'),
      body: state.when(
        loading: () => const FitLoadingState(label: 'Loading consultation...'),
        error: (error, _) => FitErrorState(
          icon: Icons.event_busy_rounded,
          title: 'Consultation unavailable',
          message: friendlyErrorMessage(error, action: 'load the consultation'),
          onRetry: () => ref.invalidate(provider),
          onBack: () => Navigator.of(context).maybePop(),
        ),
        data: (consultation) => FitPageList(
          onRefresh: () async {
            ref.invalidate(provider);
            await ref.read(provider.future);
          },
          children: [
            ConsultationTile(consultation: consultation, title: 'Consultation'),
          ],
        ),
      ),
    );
  }
}
