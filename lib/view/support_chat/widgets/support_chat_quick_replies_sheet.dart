import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../../model/support_chat/support_chat_message.dart';
import '../../../model/support_chat/support_chat_quick_reply.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/support_chat/support_chat_quick_reply_repository.dart';
import '../../../viewmodel/support_chat/support_chat_quick_replies.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';

Future<void> showSupportChatQuickReplies(
  BuildContext context,
  String viewerId,
) => showFitSheet<void>(
  context,
  dismissible: false,
  builder: (_) => _QuickRepliesSheet(viewerId: viewerId),
);

Future<SupportChatQuickReply?> pickSupportChatQuickReply(
  BuildContext context,
  String viewerId,
) => showFitSheet<SupportChatQuickReply>(
  context,
  dismissible: false,
  builder: (_) => _QuickRepliesSheet(viewerId: viewerId, picker: true),
);

class _QuickRepliesSheet extends ConsumerStatefulWidget {
  const _QuickRepliesSheet({required this.viewerId, this.picker = false});

  final String viewerId;
  final bool picker;

  @override
  ConsumerState<_QuickRepliesSheet> createState() => _QuickRepliesSheetState();
}

class _QuickRepliesSheetState extends ConsumerState<_QuickRepliesSheet> {
  final _search = TextEditingController();
  ({SupportChatQuickReply? reply})? _editor;
  bool _deleting = false;
  Object? _deleteError;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _edit([SupportChatQuickReply? reply]) {
    FocusScope.of(context).unfocus();
    setState(() {
      _editor = (reply: reply);
      _deleteError = null;
    });
  }

  Future<void> _showActions(SupportChatQuickReply reply) async {
    FocusScope.of(context).unfocus();
    final action = await showFitSheet<_ReplyAction>(
      context,
      builder: (context) => FitSheetBody(
        title: 'Reply actions',
        children: [
          FitSettingsTile(
            icon: Icons.edit_outlined,
            title: 'Edit reply',
            onTap: () => Navigator.pop(context, _ReplyAction.edit),
          ),
          FitSettingsTile(
            icon: Icons.delete_outline_rounded,
            title: 'Delete reply',
            tone: FitTone.danger,
            onTap: () => Navigator.pop(context, _ReplyAction.delete),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _ReplyAction.edit:
        _edit(reply);
      case _ReplyAction.delete:
        await _delete(reply);
      case null:
        break;
    }
  }

  Future<void> _delete(SupportChatQuickReply reply) async {
    if (_deleting) return;
    FocusScope.of(context).unfocus();
    final confirmed = await confirmAction(
      context,
      title: 'Delete quick reply?',
      message: 'This removes the template from your saved replies.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!mounted || !confirmed || _deleting) return;
    setState(() {
      _deleting = true;
      _deleteError = null;
    });
    final library = supportChatQuickRepliesProvider(widget.viewerId);
    try {
      await ref
          .read(supportChatQuickReplyRepositoryProvider)
          .delete(widget.viewerId, reply);
      if (!mounted) return;
      ref.invalidate(library);
      setState(() => _editor = null);
    } catch (error) {
      if (!mounted) return;
      if (error is QuickReplyChanged) ref.invalidate(library);
      setState(() => _deleteError = error);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider);
    final account = session.asData?.value;
    final title = widget.picker ? 'Insert quick reply' : 'Quick replies';
    final close = IconButton(
      tooltip: 'Close quick replies',
      onPressed: _deleting ? null : () => Navigator.of(context).pop(),
      icon: const Icon(Icons.close_rounded),
    );
    if (session.isLoading ||
        account?.uid != widget.viewerId ||
        account?.authorization.hasPermission('manage_own_quick_replies') !=
            true) {
      return FitSheetBody(
        title: title,
        trailing: close,
        children: [
          if (session.isLoading)
            const FitLoadingState(label: 'Checking your account')
          else
            const FitErrorState.noAccess(),
        ],
      );
    }

    final provider = supportChatQuickRepliesProvider(widget.viewerId);
    final library = ref.watch(provider);
    if (_editor case final editor?) {
      return _QuickReplyEditor(
        viewerId: widget.viewerId,
        reply: editor.reply,
        deleting: _deleting,
        deleteError: _deleteError,
        onDelete: editor.reply == null ? null : () => _delete(editor.reply!),
        onClose: (saved) {
          if (saved && editor.reply == null) _search.clear();
          setState(() {
            _editor = null;
            _deleteError = null;
          });
        },
      );
    }
    return PopScope(
      canPop: !_deleting,
      child: SlidableAutoCloseBehavior(
        child: FitSheetBody(
          title: title,
          trailing: close,
          footer: library.asData != null && !library.isLoading
              ? FilledButton.icon(
                  onPressed: _deleting ? null : _edit,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New reply'),
                )
              : null,
          children: library.when(
            skipLoadingOnRefresh: false,
            loading: () => const [
              FitLoadingState(label: 'Loading quick replies'),
            ],
            error: (error, _) => [
              FitErrorState(
                title: 'Could not load quick replies',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your quick replies',
                ),
                onRetry: () => ref.invalidate(provider),
              ),
            ],
            data: _library,
          ),
        ),
      ),
    );
  }

  List<Widget> _library(List<SupportChatQuickReply> replies) {
    if (replies.isEmpty) {
      return const [
        FitEmptyState(
          icon: Icons.quickreply_outlined,
          title: 'No quick replies yet',
          message: 'Save a reply you use often.',
        ),
      ];
    }
    final query = _search.text.trim().toLowerCase();
    final matches = replies.where(
      (reply) => reply.title.toLowerCase().contains(query),
    );
    return [
      if (_deleting) const FitLoadingState(label: 'Deleting quick reply'),
      if (_deleteError case final error?)
        FitErrorText(
          error is QuickReplyChanged
              ? 'This reply changed. Check the latest version in your list.'
              : friendlyErrorMessage(error, action: 'delete this quick reply'),
        ),
      FitSearchField(
        label: 'Search by title',
        controller: _search,
        onChanged: (_) => setState(() {}),
        onClear: () => setState(() {}),
      ),
      const SizedBox(height: AppSpacing.md),
      if (matches.isEmpty) const Text('No matching replies'),
      for (final reply in matches)
        Padding(
          key: ValueKey(reply.id),
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: _replyRow(reply),
        ),
    ];
  }

  Widget _replyRow(SupportChatQuickReply reply) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: AppRadius.card,
      child: Slidable(
        groupTag: 'quick-replies',
        enabled: !_deleting,
        endActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: .5,
          children: [
            CustomSlidableAction(
              padding: EdgeInsets.zero,
              backgroundColor: colors.secondaryContainer,
              foregroundColor: colors.onSecondaryContainer,
              onPressed: (_) => _edit(reply),
              child: const Tooltip(
                message: 'Edit saved reply',
                child: Icon(Icons.edit_outlined),
              ),
            ),
            CustomSlidableAction(
              padding: EdgeInsets.zero,
              backgroundColor: colors.errorContainer,
              foregroundColor: colors.onErrorContainer,
              onPressed: (_) => _delete(reply),
              child: const Tooltip(
                message: 'Delete saved reply',
                child: Icon(Icons.delete_outline_rounded),
              ),
            ),
          ],
        ),
        child: FitCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const IconBadge(
              icon: Icons.quickreply_outlined,
              size: AppSizes.badgeSmall,
            ),
            title: Text(reply.title),
            subtitle: Text(
              reply.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: 'Reply actions',
              onPressed: _deleting ? null : () => _showActions(reply),
              icon: const Icon(Icons.more_horiz_rounded),
            ),
            onTap: _deleting
                ? null
                : () {
                    if (widget.picker) {
                      Navigator.of(context).pop(reply);
                    } else {
                      _edit(reply);
                    }
                  },
            onLongPress: _deleting ? null : () => _showActions(reply),
          ),
        ),
      ),
    );
  }
}

class _QuickReplyEditor extends ConsumerStatefulWidget {
  const _QuickReplyEditor({
    required this.viewerId,
    required this.reply,
    required this.deleting,
    required this.deleteError,
    required this.onDelete,
    required this.onClose,
  });

  final String viewerId;
  final SupportChatQuickReply? reply;
  final bool deleting;
  final Object? deleteError;
  final VoidCallback? onDelete;
  final ValueChanged<bool> onClose;

  @override
  ConsumerState<_QuickReplyEditor> createState() => _QuickReplyEditorState();
}

enum _ReplyAction { edit, delete }

class _QuickReplyEditorState extends ConsumerState<_QuickReplyEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.reply?.title);
  late final _text = TextEditingController(text: widget.reply?.text);
  ({String title, String text, String requestId})? _lastCreate;
  bool _saving = false;
  bool _changed = false;
  String? _error;

  bool get _busy => _saving || widget.deleting;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy ||
        _changed ||
        widget.deleteError is QuickReplyChanged ||
        !_form.currentState!.validate()) {
      return;
    }
    final title = _title.text.trim();
    final text = _text.text.trim();
    final previous = _lastCreate;
    final requestId = previous?.title == title && previous?.text == text
        ? previous!.requestId
        : newPackageRequestId();
    if (widget.reply == null) {
      _lastCreate = (title: title, text: text, requestId: requestId);
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final library = supportChatQuickRepliesProvider(widget.viewerId);
    try {
      await ref
          .read(supportChatQuickReplyRepositoryProvider)
          .save(
            widget.viewerId,
            title: title,
            text: text,
            requestId: requestId,
            reply: widget.reply,
          );
      if (!mounted) return;
      ref.invalidate(library);
      widget.onClose(true);
    } catch (error) {
      if (!mounted) return;
      if (error is QuickReplyChanged) ref.invalidate(library);
      setState(() {
        _saving = false;
        _changed = error is QuickReplyChanged;
        _error = friendlyErrorMessage(error, action: 'save this quick reply');
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_busy) widget.onClose(false);
    },
    child: Form(
      key: _form,
      child: FitSheetBody(
        title: widget.reply == null ? 'New quick reply' : 'Edit quick reply',
        trailing: IconButton(
          tooltip: 'Back to quick replies',
          onPressed: _busy ? null : () => widget.onClose(false),
          icon: const Icon(Icons.close_rounded),
        ),
        children: [
          TextFormField(
            controller: _title,
            enabled: !_busy,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Title'),
            validator: (value) {
              final title = (value ?? '').trim();
              if (title.isEmpty) return 'Enter a title.';
              if (supportChatMessageLength(title) > maxQuickReplyTitleLength ||
                  title.contains(RegExp(r'[\r\n\t]'))) {
                return 'Use one line of up to $maxQuickReplyTitleLength characters.';
              }
              return null;
            },
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            controller: _text,
            enabled: !_busy,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            keyboardType: TextInputType.multiline,
            decoration: const InputDecoration(
              labelText: 'Reply text',
              helperText: 'Keep it reusable. Add client details in the chat.',
              helperMaxLines: 3,
            ),
            validator: (value) {
              final length = supportChatMessageLength(value ?? '');
              if (length == 0) return 'Enter a reply.';
              if (length > maxSupportChatMessageLength) {
                return 'Use up to $maxSupportChatMessageLength characters.';
              }
              return null;
            },
          ),
          if (_error case final error?) ...[
            const SizedBox(height: AppSpacing.sm),
            FitErrorText(error),
          ],
          if (widget.deleteError case final error?) ...[
            const SizedBox(height: AppSpacing.sm),
            FitErrorText(
              friendlyErrorMessage(error, action: 'delete this quick reply'),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          FilledButton.icon(
            onPressed:
                _busy || _changed || widget.deleteError is QuickReplyChanged
                ? null
                : _save,
            icon: _saving
                ? const FitSpinner(semanticsLabel: 'Saving quick reply')
                : const Icon(Icons.check_rounded),
            label: const Text('Save reply'),
          ),
          if (widget.onDelete case final delete?)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed:
                  _busy || _changed || widget.deleteError is QuickReplyChanged
                  ? null
                  : delete,
              icon: widget.deleting
                  ? const FitSpinner(semanticsLabel: 'Deleting quick reply')
                  : const Icon(Icons.delete_outline_rounded),
              label: const Text('Delete reply'),
            ),
        ],
      ),
    ),
  );
}
