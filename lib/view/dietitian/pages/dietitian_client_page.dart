import '../../../viewmodel/nutrition/food_alternative_history.dart';
import '../../nutrition/pages/manage_food_alternatives_page.dart';
import '../../follow_ups.dart';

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
import '../../shared/person_header.dart';
import '../widgets/client_water_target_section.dart';
import '../widgets/dietitian_meal_adherence_section.dart';
import '../../../repo/shared/friendly_error.dart';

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
      ref.invalidate(clientWaterTargetProvider(clientId));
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
      appBar: const FitAppBar(title: 'Assigned client'),
      body: state.when(
        loading: () => const FitLoadingState(),
        error: (error, _) {
          // A client who is no longer assigned never loads again.
          final canRetry =
              error is! NotificationDestinationException || error.canRetry;
          return FitErrorState(
            title: 'Could not load this client',
            message: friendlyErrorMessage(error, action: 'load this client'),
            icon: canRetry
                ? Icons.error_outline_rounded
                : Icons.lock_outline_rounded,
            onRetry: canRetry ? () => ref.invalidate(provider) : null,
            onBack: canRetry ? null : () => Navigator.of(context).maybePop(),
          );
        },
        data: (record) => FitPageList(
          onRefresh: refresh,
          children: [
            PersonHeader(
              key: const Key('dietitian_client_header'),
              name: record.title,
              email: _email(record),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              key: const Key('dietitian_client_records_button'),
              onPressed: () => openRecords(record.title),
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Records and diet plans'),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              key: const Key('dietitian_client_intake_button'),
              onPressed: openIntake,
              icon: const Icon(Icons.assignment_outlined),
              label: const Text('Open full intake form'),
            ),
            const SizedBox(height: AppSpacing.section),
            OutlinedButton.icon(
              onPressed: () {
                final AlternativeDestination destination = (
                  tab: AlternativeTab.approvals,
                  client: (id: clientId, name: record.title),
                  filters: emptyApprovalHistoryFilters,
                );
                context.push(
                  AppRoutes.dietitianExchangeLists,
                  extra: destination,
                );
              },
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Food alternatives'),
            ),
            const SizedBox(height: AppSpacing.section),
            AddFollowUp(clientId),
            const SizedBox(height: AppSpacing.md),
            const SectionHeader(title: 'Onboarding'),
            const SizedBox(height: AppSpacing.md),
            ClientOnboardingProgressCard(
              clientId: clientId,
              assigned: true,
              compact: true,
              autoRefresh: false,
              onOpenIntake: openIntake,
            ),
            const SizedBox(height: AppSpacing.section),
            DietitianMealAdherenceSection(clientId: clientId),
            const SizedBox(height: AppSpacing.section),
            ClientWaterTargetSection(clientId: clientId),
            const SizedBox(height: AppSpacing.section),
            ConsultationCard(clientId: clientId, manage: true, assigned: true),
            if (_details(record) case final details
                when details.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.section),
              FitSection(
                title: 'Assignment',
                children: [
                  for (final field in details)
                    FitDetailRow(label: field.label, value: field.value),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String? _email(NotificationDestinationRecord record) => record.fields
      .where((field) => field.label == 'Email')
      .map((field) => field.value)
      .firstOrNull;

  /// Fields other than the email, which the header already shows.
  static List<NotificationDestinationField> _details(
    NotificationDestinationRecord record,
  ) => record.fields.where((field) => field.label != 'Email').toList();
}
