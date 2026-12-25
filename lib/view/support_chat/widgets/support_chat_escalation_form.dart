import 'package:flutter/material.dart';

import '../../../model/shared/support_chat_text.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// The most client messages one escalation may share; the server checks it too.
const maxEscalationMessages = 20;

/// Staff write the reason and choose which of the client's loaded text
/// messages the dietitian may read. Stays open with everything entered when
/// [onSubmit] fails; pops true once it is saved.
class SupportChatEscalationForm extends StatefulWidget {
  const SupportChatEscalationForm({
    required this.messages,
    required this.onSubmit,
    super.key,
  });

  /// The client's own text messages, oldest first.
  final List<SupportChatMessage> messages;
  final Future<void> Function(String reason, List<String> messageIds) onSubmit;

  @override
  State<SupportChatEscalationForm> createState() =>
      _SupportChatEscalationFormState();
}

class _SupportChatEscalationFormState extends State<SupportChatEscalationForm> {
  final _reason = TextEditingController();
  final _selected = <String>{};
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_reason.text.trim(), [
        for (final message in widget.messages)
          if (_selected.contains(message.id)) message.id,
      ]);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = friendlyErrorMessage(error, action: 'escalate this concern');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final full = _selected.length >= maxEscalationMessages;
    return PopScope(
      canPop: !_sending,
      child: FitSheetBody(
        title: SupportChatScreenText.escalateTitle,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: [
            if (_error case final error?)
              FitErrorText(error, key: const Key('chat_escalation_error')),
            FilledButton(
              key: const Key('chat_escalation_submit'),
              onPressed: _sending || _reason.text.trim().isEmpty
                  ? null
                  : _submit,
              child: Text(
                _sending
                    ? 'Sharing…'
                    : _selected.isEmpty
                    ? 'Share the reason only'
                    : 'Share the reason and ${_selected.length} '
                          '${_selected.length == 1 ? 'message' : 'messages'}',
              ),
            ),
          ],
        ),
        children: [
          const Text(SupportChatScreenText.escalateMessage),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            key: const Key('chat_escalation_reason'),
            controller: _reason,
            enabled: !_sending,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: SupportChatScreenText.escalateReasonLabel,
            ),
            minLines: 2,
            maxLines: 4,
            maxLength: 1000,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            SupportChatScreenText.escalateMessagesTitle,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            widget.messages.isEmpty
                ? SupportChatScreenText.escalateNoMessages
                : SupportChatScreenText.escalateMessagesHelp,
            style: muted,
          ),
          if (full) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'You can share up to $maxEscalationMessages messages.',
              style: muted,
            ),
          ],
          // The newest message first: usually the one the concern is about.
          for (final message in widget.messages.reversed)
            CheckboxListTile(
              key: Key('chat_escalation_message_${message.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _selected.contains(message.id),
              onChanged: _sending || (full && !_selected.contains(message.id))
                  ? null
                  : (selected) => setState(
                      () => selected == true
                          ? _selected.add(message.id)
                          : _selected.remove(message.id),
                    ),
              title: Text(
                message.text!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(formatDateTime(message.createdAt.toLocal())),
            ),
        ],
      ),
    );
  }
}
