import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/support_chat_escalation.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/support_chat/support_chat_repository.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/status_badges.dart';
import 'support_chat_escalation_form.dart';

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
    this.consentUpdateRequired = false,
    super.key,
  });

  final SupportChatTarget target;
  final bool dietitian;
  final bool client;

  /// The client has not agreed to the current wording yet (client only).
  final bool consentUpdateRequired;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<SupportChatEscalationActions> createState() =>
      _SupportChatEscalationActionsState();
}

class _SupportChatEscalationActionsState
    extends ConsumerState<SupportChatEscalationActions> {
  bool _updating = false;

  Future<void> _escalate() async {
    final thread = ref
        .read(supportChatControllerProvider(widget.target))
        .asData
        ?.value;
    final sent = await showFitSheet<bool>(
      context,
      builder: (_) => SupportChatEscalationForm(
        messages: [
          for (final message
              in thread?.messages ?? const <SupportChatMessage>[])
            if (message.fromClient && message.text != null) message,
        ],
        onSubmit: (reason, messageIds) => ref
            .read(supportChatRepositoryProvider)
            .changeEscalation(
              widget.target.clientId,
              viewerId: widget.target.viewerId,
              resolve: false,
              text: reason,
              messageIds: messageIds,
            ),
      ),
    );
    if (!mounted || sent != true) return;
    ref.invalidate(supportChatEscalationProvider(widget.target));
    ScaffoldMessenger.of(context).showMessage(
      'Concern sent to the dietitian. The client has been notified.',
      tone: FitTone.success,
    );
  }

  Future<void> _resolve() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _ResolveDialog(),
    );
    if (!mounted || text == null) return;
    setState(() => _updating = true);
    try {
      await ref
          .read(supportChatRepositoryProvider)
          .changeEscalation(
            widget.target.clientId,
            viewerId: widget.target.viewerId,
            resolve: true,
            text: text,
          );
      if (!mounted) return;
      ref.invalidate(dietitianEscalatedRequestsControllerProvider);
      ScaffoldMessenger.of(context)
          .showMessage('Escalation resolved.', tone: FitTone.success);
      // Resolving ends this dietitian's access, so the page has nothing left.
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.pop();
      } else {
        await widget.onChanged();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'resolve this concern'),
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
    final open = status?.isOpen ?? false;
    if (widget.client) {
      if (status == null) return const SizedBox.shrink();
      return TextButton.icon(
        key: const Key('chat_shared_with_dietitian'),
        onPressed: () => _details(escalation!),
        icon: Icon(supportChatEscalationStatusIcon(status)),
        label: Text(
          open
              ? 'Shared with your dietitian'
              : 'Shared with your dietitian · '
                    '${supportChatEscalationStatusLabel(status)}',
        ),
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
        if (widget.dietitian && open)
          TextButton.icon(
            key: const Key('chat_resolve_escalation'),
            onPressed: _updating ? null : _resolve,
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Resolve'),
          ),
        if (!widget.dietitian && !open)
          TextButton.icon(
            key: const Key('chat_escalate_concern'),
            onPressed: _updating || (state.isLoading && !state.hasValue)
                ? null
                : _escalate,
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
        title: widget.client ? SupportChatScreenText.sharedTitle : 'Escalation',
        children: [
          StatusChip(
            label: supportChatEscalationStatusLabel(escalation.status),
            tone: supportChatEscalationStatusTone(escalation.status),
            icon: supportChatEscalationStatusIcon(escalation.status),
          ),
          if (escalation.reason case final reason?) ...[
            const SizedBox(height: AppSpacing.md),
            if (widget.client) ...[
              Text(
                SupportChatScreenText.sharedReasonTitle,
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            Text(reason),
            const SizedBox(height: AppSpacing.xs),
            Text(
              MaterialLocalizations.of(sheetContext)
                  .formatMediumDate(escalation.escalatedAt.toLocal()),
            ),
          ],
          if (escalation.sharedMessageCount case final count?) ...[
            const SizedBox(height: AppSpacing.md),
            Text(switch (count) {
              0 => 'No messages were selected.',
              1 => '1 message was selected.',
              _ => '$count messages were selected.',
            }),
          ],
          if (widget.client) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              !escalation.status.isOpen
                  ? SupportChatScreenText.sharedEnded
                  : widget.consentUpdateRequired
                  ? SupportChatScreenText.sharedPaused
                  : SupportChatScreenText.sharedOpen,
            ),
            if (escalation.status.isOpen && !widget.consentUpdateRequired) ...[
              const SizedBox(height: AppSpacing.md),
              const Text(
                'To follow up with the dietitian, reply directly to their message.',
              ),
            ],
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

class _ResolveDialog extends StatefulWidget {
  const _ResolveDialog();

  @override
  State<_ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<_ResolveDialog> {
  String _text = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Resolve escalation'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          const Text('You will no longer be able to see this conversation.'),
          TextField(
            onChanged: (value) => setState(() => _text = value.trim()),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Resolution summary'),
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
        child: const Text('Resolve'),
      ),
    ],
  );
}
