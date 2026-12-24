import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/support_chat/support_chat_escalation.dart';
import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/support_chat/support_chat_repository.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/status_badges.dart';

final supportChatEscalationProvider = FutureProvider.autoDispose
    .family<SupportChatEscalation?, SupportChatTarget>((ref, target) {
      return ref
          .watch(supportChatRepositoryProvider)
          .escalation(target.clientId, viewerId: target.viewerId);
    }, retry: (_, _) => null);

class SupportChatEscalationActions extends ConsumerStatefulWidget {
  const SupportChatEscalationActions({
    required this.target,
    required this.dietitian,
    required this.client,
    required this.onChanged,
    super.key,
  });

  final SupportChatTarget target;
  final bool dietitian;
  final bool client;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<SupportChatEscalationActions> createState() =>
      _SupportChatEscalationActionsState();
}

class _SupportChatEscalationActionsState
    extends ConsumerState<SupportChatEscalationActions> {
  bool _updating = false;

  Future<void> _change({required bool resolve}) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _EscalationDialog(resolve: resolve),
    );
    if (!mounted || text == null) return;
    setState(() => _updating = true);
    try {
      await ref
          .read(supportChatRepositoryProvider)
          .changeEscalation(
            widget.target.clientId,
            viewerId: widget.target.viewerId,
            resolve: resolve,
            text: text,
          );
      if (!mounted) return;
      ref.invalidate(dietitianEscalatedRequestsControllerProvider);
      if (resolve) await widget.onChanged();
      if (!mounted) return;
      ref.invalidate(supportChatEscalationProvider(widget.target));
      ScaffoldMessenger.of(context).showMessage(
        resolve ? 'Escalation resolved.' : 'Concern sent to the dietitian.',
        tone: FitTone.success,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(
          error,
          action: resolve ? 'resolve this concern' : 'escalate this concern',
        ),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = supportChatEscalationProvider(widget.target);
    final state = ref.watch(provider);
    final escalation = state.hasError ? null : state.value;
    final status = escalation?.status;
    final resolved = status == SupportChatEscalationStatus.resolved;
    if (widget.client) {
      if (status == null) return const SizedBox.shrink();
      return TextButton.icon(
        onPressed: () => _details(escalation!),
        icon: Icon(supportChatEscalationStatusIcon(status)),
        label: Text('Escalation · ${supportChatEscalationStatusLabel(status)}'),
      );
    }
    if (state.hasError && widget.dietitian) {
      return TextButton.icon(
        onPressed: () => ref.invalidate(provider),
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Retry escalation details'),
      );
    }
    if (escalation == null && widget.dietitian) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.xs,
      children: [
        if (escalation != null)
          TextButton.icon(
            onPressed: () => _details(escalation),
            icon: Icon(supportChatEscalationStatusIcon(status!)),
            label: Text(
              'Concern · ${supportChatEscalationStatusLabel(status)}',
            ),
          ),
        if (widget.dietitian && status != null && !resolved)
          TextButton.icon(
            key: const Key('chat_resolve_escalation'),
            onPressed: _updating ? null : () => _change(resolve: true),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Resolve'),
          ),
        if (!widget.dietitian && (escalation == null || resolved))
          TextButton.icon(
            key: const Key('chat_escalate_concern'),
            onPressed: _updating || (state.isLoading && !state.hasValue)
                ? null
                : () => _change(resolve: false),
            icon: const Icon(Icons.medical_services_outlined),
            label: const Text('Escalate concern'),
          ),
      ],
    );
  }

  Future<void> _details(SupportChatEscalation escalation) async {
    final action = await showFitSheet<String>(
      context,
      builder: (sheetContext) => FitSheetBody(
        title: 'Escalation',
        children: [
          StatusChip(
            label: supportChatEscalationStatusLabel(escalation.status),
            tone: supportChatEscalationStatusTone(escalation.status),
            icon: supportChatEscalationStatusIcon(escalation.status),
          ),
          if (escalation.reason case final reason?) ...[
            const SizedBox(height: AppSpacing.md),
            Text(reason),
            const SizedBox(height: AppSpacing.xs),
            Text(
              MaterialLocalizations.of(sheetContext)
                  .formatMediumDate(escalation.escalatedAt.toLocal()),
            ),
          ],
          if (widget.client &&
              escalation.status != SupportChatEscalationStatus.resolved) ...[
            const SizedBox(height: AppSpacing.md),
            const Text(
              'To follow up with the dietitian, reply directly to their message.',
            ),
          ],
          if (widget.dietitian) ...[
            const SizedBox(height: AppSpacing.md),
            FitSettingsTile(
              icon: Icons.history_rounded,
              title: 'Escalation history',
              onTap: () => Navigator.pop(sheetContext, 'history'),
            ),
          ],
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'history') {
      await context.push<void>(
        AppRoutes.dietitianEscalationAuditPath(escalation.clientId),
      );
    }
  }
}

class _EscalationDialog extends StatefulWidget {
  const _EscalationDialog({required this.resolve});

  final bool resolve;

  @override
  State<_EscalationDialog> createState() => _EscalationDialogState();
}

class _EscalationDialogState extends State<_EscalationDialog> {
  String _text = '';

  @override
  Widget build(BuildContext context) {
    final resolve = widget.resolve;
    return AlertDialog(
      title: Text(resolve ? 'Resolve escalation' : 'Escalate to dietitian'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            if (!resolve)
              const Text(
                'Summarize the concern and share only the details the dietitian needs.',
              ),
            TextField(
              onChanged: (value) => setState(() => _text = value.trim()),
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: resolve
                    ? 'Resolution summary'
                    : 'Reason for escalation',
              ),
              minLines: 2,
              maxLines: 4,
              maxLength: 1000,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _text.isEmpty ? null : () => Navigator.pop(context, _text),
          child: Text(resolve ? 'Resolve' : 'Escalate'),
        ),
      ],
    );
  }
}
