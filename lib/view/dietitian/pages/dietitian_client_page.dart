import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/notifications/notification_destination_record.dart';
import '../../../model/notifications/notification_entity.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../repo/notifications/notification_destination_remote_datasource.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_meal_adherence_controller.dart';
import '../../../viewmodel/notifications/notification_destination_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../routes/app_routes.dart';
import '../widgets/dietitian_meal_adherence_section.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/top_back_button.dart';

/// A dietitian's overview of one assigned client: who they are, where they
/// are in onboarding, their consultation, and links to the intake and to
/// records and diet plans. It loads the same assignment record as before;
/// every action opens an existing, permission-gated page.
class DietitianClientPage extends ConsumerWidget {
  const DietitianClientPage({required this.clientId, super.key});

  final String clientId;

  NotificationDestinationRequest get _request => NotificationDestinationRequest(
    type: NotificationType.assignment,
    referenceId: clientId,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = notificationDestinationProvider(_request);
    final state = ref.watch(provider);

    Future<void> refresh() async {
      ref.invalidate(provider);
      ref.invalidate(assignedOnboardingJourneyProvider(clientId));
      ref.invalidate(clientConsultationsProvider(clientId));
      refreshDietitianMealAdherence(ref, clientId);
      await ref
          .read(provider.future)
          .then<void>((_) {}, onError: (Object _) {});
    }

    void openRecords(String? clientName) => context.pushNamed(
      AppRoutes.assignedClientRecordsName,
      pathParameters: {'id': clientId},
      extra: clientName,
    );
    void openIntake() => context.pushNamed(
      AppRoutes.dietitianClientIntakeName,
      pathParameters: {'id': clientId},
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Assigned Client'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: state.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) =>
              _LoadError(error: error, onRetry: () => ref.invalidate(provider)),
          data: (record) => RefreshIndicator(
            onRefresh: refresh,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    _ClientHeader(record: record),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('dietitian_client_records_button'),
                      onPressed: () => openRecords(record.title),
                      icon: const Icon(Icons.folder_open_outlined),
                      label: const Text('Records and diet plans'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('dietitian_client_intake_button'),
                      onPressed: openIntake,
                      icon: const Icon(Icons.assignment_outlined),
                      label: const Text('Open full intake form'),
                    ),
                    const SizedBox(height: 20),
                    const SectionHeader(title: 'Onboarding'),
                    const SizedBox(height: 12),
                    ClientOnboardingProgressCard(
                      clientId: clientId,
                      assigned: true,
                      compact: true,
                      autoRefresh: false,
                      onOpenIntake: openIntake,
                    ),
                    const SizedBox(height: 20),
                    DietitianMealAdherenceSection(clientId: clientId),
                    const SizedBox(height: 20),
                    ConsultationCard(
                      clientId: clientId,
                      manage: true,
                      assigned: true,
                    ),
                    if (_details(record) case final details
                        when details.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      const SectionHeader(title: 'Assignment'),
                      const SizedBox(height: 12),
                      FitCard(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            for (final (index, field) in details.indexed) ...[
                              ListTile(
                                dense: true,
                                title: Text(field.label),
                                subtitle: Text(field.value),
                              ),
                              if (index < details.length - 1)
                                const Divider(
                                  height: 1,
                                  indent: 16,
                                  endIndent: 16,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Fields other than the email, which the header already shows.
  static List<NotificationDestinationField> _details(
    NotificationDestinationRecord record,
  ) => record.fields.where((field) => field.label != 'Email').toList();
}

class _ClientHeader extends StatelessWidget {
  const _ClientHeader({required this.record});

  final NotificationDestinationRecord record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final email = record.fields
        .where((field) => field.label == 'Email')
        .map((field) => field.value)
        .firstOrNull;
    return GradientHeader(
      key: const Key('dietitian_client_header'),
      borderRadius: BorderRadius.circular(24),
      child: Row(
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 28,
              backgroundColor: colors.primaryContainer,
              child: Text(
                _initials(record.title),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (email != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    email,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
    return letters.isEmpty ? '?' : letters;
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final failure = error is NotificationDestinationException
        ? error as NotificationDestinationException
        : null;
    final canRetry = failure?.canRetry ?? true;
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconBadge(
              icon: canRetry
                  ? Icons.error_outline_rounded
                  : Icons.lock_outline_rounded,
              tone: FitTone.danger,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              'Could not load this client',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              friendlyErrorMessage(error, action: 'load this client'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            if (canRetry)
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              )
            else
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
                label: const Text('Go back'),
              ),
          ],
        ),
      ),
    );
  }
}
