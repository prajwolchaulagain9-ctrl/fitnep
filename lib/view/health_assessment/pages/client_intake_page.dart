import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../repo/health_assessment/intake_history_repository.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../viewmodel/dietitian/pending_intake_reviews_controller.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../widgets/intake_priority_card.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../shared/formats.dart';

class ClientIntakePage extends ConsumerStatefulWidget {
  const ClientIntakePage({
    super.key,
    required this.clientId,
    required this.viewerId,
    this.readOnly = false,
    this.version,
  });

  final String clientId;
  final String viewerId;
  final bool readOnly;
  final int? version;

  @override
  ConsumerState<ClientIntakePage> createState() => _ClientIntakePageState();
}

class _ClientIntakePageState extends ConsumerState<ClientIntakePage> {
  late final AppLifecycleListener _lifecycleListener;
  bool _isSaving = false;

  FutureProvider<ClientIntake> get _provider => switch (widget.version) {
    final version? => intakeVersionProvider((
      clientId: widget.clientId,
      viewerId: widget.viewerId,
      version: version,
    )),
    _ when widget.readOnly => ownClientIntakeProvider(widget.viewerId),
    _ => clientIntakeProvider((
      clientId: widget.clientId,
      viewerId: widget.viewerId,
    )),
  };

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _reload);
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _reload() => ref.invalidate(_provider);

  @override
  Widget build(BuildContext context) {
    final intake = ref.watch(_provider);
    final version = widget.version;
    return Scaffold(
      appBar: FitAppBar(
        title: version != null
            ? 'Intake version $version'
            : widget.readOnly
            ? 'Your intake form'
            : 'Client intake form',
        actions: [
          if (version == null &&
              intake.hasValue &&
              !intake.isLoading &&
              !intake.hasError)
            IconButton(
              tooltip: 'Intake history',
              icon: const Icon(Icons.history_rounded),
              onPressed: () => context.pushNamed(
                widget.readOnly
                    ? AppRoutes.ownIntakeHistoryName
                    : AppRoutes.dietitianIntakeHistoryName,
                pathParameters: {if (!widget.readOnly) 'id': widget.clientId},
              ),
            ),
          IconButton(
            onPressed: _isSaving ? null : _reload,
            tooltip: 'Refresh intake',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: intake.when(
        skipLoadingOnRefresh: false,
        skipLoadingOnReload: false,
        data: (value) => _IntakeView(
          intake: value,
          isSaving: _isSaving,
          readOnly: widget.readOnly,
          showingOwnIntake: widget.viewerId == widget.clientId,
          onOpenEditor: widget.readOnly && version == null
              ? () async {
                  await context.push(AppRoutes.ownProfile);
                  if (mounted) _reload();
                }
              : null,
          onMarkReviewed: () => _markReviewed(value),
          onRequestMissingInformation: () => _requestInformation(
            value,
            ClientIntakeReviewAction.missingInformation,
          ),
          onRequestClarification: () => _requestInformation(
            value,
            ClientIntakeReviewAction.clarificationRequested,
          ),
        ),
        loading: () => const FitLoadingState(),
        error: (error, _) => FitErrorState(
          icon: Icons.description_outlined,
          title: 'Intake unavailable',
          message: friendlyErrorMessage(error, action: 'load the intake'),
          onRetry: error is ClientIntakeException && !error.canRetry
              ? null
              : _reload,
        ),
      ),
    );
  }

  Future<void> _markReviewed(ClientIntake intake) async {
    final confirmed = await confirmAction(
      context,
      title: 'Mark form as reviewed?',
      message: 'This confirms that the submitted intake information has been reviewed.',
      confirmLabel: 'Mark reviewed',
    );
    if (confirmed && mounted) {
      await _saveReview(intake, ClientIntakeReviewAction.reviewed);
    }
  }

  Future<void> _requestInformation(
    ClientIntake intake,
    ClientIntakeReviewAction action,
  ) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _RequestInformationDialog(action: action),
    );
    if (note != null && mounted) await _saveReview(intake, action, note: note);
  }

  Future<void> _saveReview(
    ClientIntake intake,
    ClientIntakeReviewAction action, {
    String? note,
  }) async {
    if (_isSaving) return;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _isSaving = true);
    try {
      await ref
          .read(clientIntakeRepositoryProvider)
          .updateReview(
            clientId: intake.clientId,
            action: action,
            note: note,
            expectedVersion: intake.version,
            expectedReviewRevision: intake.reviewRevision,
          );
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showMessage(
        action == ClientIntakeReviewAction.reviewed
            ? 'Intake form marked as reviewed.'
            : 'Information request saved.',
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      // The server may have saved the review before the response was lost.
      _reload();
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'save the review'),
        tone: FitTone.danger,
      );
    } finally {
      refreshPendingIntakeReviews(container);
      if (mounted) setState(() => _isSaving = false);
    }
  }
}

class _IntakeView extends StatelessWidget {
  const _IntakeView({
    required this.intake,
    required this.isSaving,
    required this.showingOwnIntake,
    this.readOnly = false,
    this.onOpenEditor,
    required this.onMarkReviewed,
    required this.onRequestMissingInformation,
    required this.onRequestClarification,
  });

  final ClientIntake intake;
  final bool readOnly;
  final bool isSaving;
  final bool showingOwnIntake;
  final VoidCallback? onOpenEditor;
  final VoidCallback onMarkReviewed;
  final VoidCallback onRequestMissingInformation;
  final VoidCallback onRequestClarification;

  @override
  Widget build(BuildContext context) {
    final sections = showingOwnIntake
        ? [
            for (final section in intake.sections)
              if (section.fields.where(_showOwnField).toList() case final fields
                  when fields.isNotEmpty)
                ClientIntakeSection(title: section.title, fields: fields),
          ]
        : intake.sections;
    return FitPageList(
      children: [
        _ReviewStatusCard(intake: intake),
        if (onOpenEditor case final edit?) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: edit,
            icon: const Icon(Icons.edit_outlined),
            label: Text(
              intake.status == ClientIntakeStatus.informationRequested
                  ? 'Respond to request'
                  : 'Edit intake',
            ),
          ),
        ],
        const SizedBox(height: 16),
        IntakePriorityCard(
          title: 'Allergies',
          values: intake.allergies,
          icon: Icons.warning_amber_rounded,
          tone: FitTone.danger,
        ),
        const SizedBox(height: 12),
        IntakePriorityCard(
          title: 'Medical conditions',
          values: intake.medicalConditions,
          icon: Icons.medical_information_outlined,
          tone: FitTone.warning,
        ),
        const SizedBox(height: 24),
        SectionHeader(title: 'Complete intake', subtitle: _dateSummary),
        const SizedBox(height: 12),
        for (final section in sections) ...[
          _IntakeSectionCard(section: section),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 12),
        if (!readOnly)
          _ReviewActionsCard(
            isSaving: isSaving,
            onMarkReviewed: onMarkReviewed,
            onRequestMissingInformation: onRequestMissingInformation,
            onRequestClarification: onRequestClarification,
          ),
      ],
    );
  }

  // Keep historical measurements available to care-team reviewers.
  static bool _showOwnField(ClientIntakeField field) =>
      !_extraMeasurement.hasMatch(field.label.trim());

  static final _extraMeasurement = RegExp(
    r'^(waist|hips?|chest|feet|foot)( (size|circumference))?( \(?cm\)?)?$',
    caseSensitive: false,
  );

  String get _dateSummary {
    final date = intake.updatedAt ?? intake.submittedAt;
    if (date == null) return 'Submitted intake information';
    final prefix = intake.updatedAt == null ? 'Submitted' : 'Last updated';
    return '$prefix ${formatDateTime(date)}';
  }
}

class _ReviewStatusCard extends StatelessWidget {
  const _ReviewStatusCard({required this.intake});

  final ClientIntake intake;

  @override
  Widget build(BuildContext context) {
    final (title, description, icon, tone) = switch (intake.status) {
      ClientIntakeStatus.reviewed => (
        'Reviewed',
        'The intake form has been reviewed.',
        Icons.check_circle_outline_rounded,
        FitTone.success,
      ),
      ClientIntakeStatus.informationRequested => (
        'Pending information',
        _requestDescription,
        Icons.info_outline_rounded,
        FitTone.warning,
      ),
      ClientIntakeStatus.submitted => (
        'Awaiting review',
        'The submitted information is awaiting your care team’s review.',
        Icons.schedule_rounded,
        FitTone.info,
      ),
    };
    return FitNotice(
      tone: tone,
      icon: icon,
      title: title,
      message: description,
      child: intake.reviewNote == null && intake.reviewUpdatedAt == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xxs,
              children: [
                if (intake.reviewNote case final note?)
                  Text(
                    note,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                if (intake.reviewUpdatedAt case final date?)
                  Text('Updated ${formatDateTime(date)}'),
              ],
            ),
    );
  }

  String get _requestDescription => switch (intake.reviewAction) {
    ClientIntakeReviewAction.clarificationRequested =>
      'Clarification has been requested from the client.',
    _ => 'Missing information has been requested from the client.',
  };
}

class _ReviewActionsCard extends StatelessWidget {
  const _ReviewActionsCard({
    required this.isSaving,
    required this.onMarkReviewed,
    required this.onRequestMissingInformation,
    required this.onRequestClarification,
  });

  final bool isSaving;
  final VoidCallback onMarkReviewed;
  final VoidCallback onRequestMissingInformation;
  final VoidCallback onRequestClarification;

  @override
  Widget build(BuildContext context) {
    return FitCard(
      key: const Key('intake_review_actions'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.fact_check_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Review form',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Save one outcome for this intake form.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isSaving) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: isSaving ? null : onMarkReviewed,
            icon: const Icon(Icons.check_rounded),
            label: const Text('Mark as reviewed'),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: isSaving ? null : onRequestMissingInformation,
            icon: const Icon(Icons.playlist_add_rounded),
            label: const Text('Request missing information'),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: isSaving ? null : onRequestClarification,
            icon: const Icon(Icons.help_outline_rounded),
            label: const Text('Request clarification'),
          ),
        ],
      ),
    );
  }
}

class _RequestInformationDialog extends StatefulWidget {
  const _RequestInformationDialog({required this.action});

  final ClientIntakeReviewAction action;

  @override
  State<_RequestInformationDialog> createState() =>
      _RequestInformationDialogState();
}

class _RequestInformationDialogState extends State<_RequestInformationDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clarification =
        widget.action == ClientIntakeReviewAction.clarificationRequested;
    return AlertDialog(
      title: Text(
        clarification ? 'Request clarification' : 'Request missing information',
      ),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          maxLength: 1000,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: clarification
                ? 'What needs clarification?'
                : 'What information is missing?',
            alignLabelWithHint: true,
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Describe what the client needs to provide.'
              : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.of(context).pop(_controller.text.trim());
          },
          child: const Text('Send request'),
        ),
      ],
    );
  }
}

class _IntakeSectionCard extends StatelessWidget {
  const _IntakeSectionCard({required this.section});

  final ClientIntakeSection section;

  @override
  Widget build(BuildContext context) {
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(section.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xxs),
          for (var index = 0; index < section.fields.length; index++) ...[
            FitDetailRow(
              label: section.fields[index].label,
              value: section.fields[index].value,
            ),
            if (index < section.fields.length - 1) const Divider(height: 1),
          ],
        ],
      ),
    );
  }
}
