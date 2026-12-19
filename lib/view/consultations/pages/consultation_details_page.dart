import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/consultations/consultation_controller.dart';
import '../widgets/consultation_details_view.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/top_back_button.dart';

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
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Consultation'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: state.when(
          loading: () =>
              const FitLoadingState(label: 'Loading consultation...'),
          error: (error, _) => _ConsultationErrorView(
            error: error,
            onRetry: () => ref.invalidate(provider),
            onBack: () => Navigator.of(context).maybePop(),
          ),
          data: (consultation) => RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(provider);
              await ref.read(provider.future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  'Consultation',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                            ),
                            ConsultationStatusChip(
                              status: consultation.status,
                              upcoming: consultation.isUpcoming,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ConsultationDetailsView(consultation: consultation),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConsultationErrorView extends StatelessWidget {
  const _ConsultationErrorView({
    required this.error,
    required this.onRetry,
    required this.onBack,
  });

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.event_busy_rounded,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 18),
            Text(
              'Consultation unavailable',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 10),
            Text(
              friendlyErrorMessage(error, action: 'load the consultation'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text('Go back'),
                ),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
