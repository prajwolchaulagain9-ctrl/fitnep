import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../model/support_chat/support_chat_attachment_draft.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/support_chat/support_chat_attachment_picker.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import 'support_chat_reply.dart';

class SupportChatComposer extends ConsumerStatefulWidget {
  const SupportChatComposer({
    required this.text,
    required this.ownChat,
    required this.sending,
    required this.sendError,
    required this.onSend,
    required this.onPreviewAttachment,
    required this.replyTo,
    required this.onClearReply,
    super.key,
  });

  final TextEditingController text;
  final bool ownChat;
  final bool sending;
  final String? sendError;
  final VoidCallback onSend;
  final Future<bool> Function(SupportChatAttachmentDraft) onPreviewAttachment;
  final SupportChatReplyQuote? replyTo;
  final VoidCallback onClearReply;

  @override
  ConsumerState<SupportChatComposer> createState() =>
      _SupportChatComposerState();
}

class _SupportChatComposerState extends ConsumerState<SupportChatComposer> {
  final _textFocus = FocusNode();
  bool _trayOpen = false;
  bool _picking = false;
  SupportChatAttachmentDraft? _selectedFile;

  Key _key(String name) =>
      Key('${widget.ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _textFocus.addListener(_onTextFocus);
  }

  @override
  void didUpdateWidget(covariant SupportChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.replyTo != null && widget.replyTo != oldWidget.replyTo) {
      _textFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _textFocus.dispose();
    super.dispose();
  }

  void _onTextFocus() {
    if (_trayOpen && _textFocus.hasFocus) {
      setState(() => _trayOpen = false);
    }
  }

  void _toggleTray() {
    setState(() => _trayOpen = !_trayOpen);
    if (_trayOpen) {
      _textFocus.unfocus();
    } else {
      _textFocus.requestFocus();
    }
  }

  Future<void> _pick(SupportChatAttachmentSource source) async {
    if (_picking || widget.sending) return;
    setState(() => _picking = true);
    try {
      final file = await ref
          .read(supportChatAttachmentPickerProvider)
          .pick(source);
      if (!mounted || file == null) return;
      setState(() {
        _selectedFile = file;
        _trayOpen = false;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        supportChatAttachmentPickerError(error, source),
        tone: FitTone.danger,
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _previewAttachment() async {
    final file = _selectedFile;
    if (file == null || _picking || widget.sending) return;
    _textFocus.unfocus();
    final sent = await widget.onPreviewAttachment(file);
    if (mounted && sent) setState(() => _selectedFile = null);
  }

  @override
  Widget build(BuildContext context) {
    final canPick = !_picking && !widget.sending;
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_trayOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _trayOpen) setState(() => _trayOpen = false);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.replyTo case final quote?)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: SupportChatQuote(
                key: _key('reply_draft'),
                quote: quote,
                onClear: widget.sending ? null : widget.onClearReply,
              ),
            ),
          if (widget.sendError case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: FitErrorText(error, key: _key('send_error')),
            ),
          if (_selectedFile case final file?)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _fileRow(file),
            ),
          ValueListenableBuilder(
            valueListenable: widget.text,
            builder: (context, value, _) {
              final length = supportChatMessageLength(value.text);
              final tooLong = length > maxSupportChatMessageLength;
              final number = NumberFormat.decimalPattern();
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: AppSpacing.xxs,
                children: [
                  IconButton(
                    key: _key('attachments'),
                    tooltip: _trayOpen ? 'Show keyboard' : 'Add attachment',
                    isSelected: _trayOpen,
                    onPressed: canPick ? _toggleTray : null,
                    icon: const Icon(Icons.add_rounded),
                    selectedIcon: const Icon(Icons.keyboard_alt_outlined),
                  ),
                  Expanded(
                    child: TextField(
                      key: _key('input'),
                      controller: widget.text,
                      focusNode: _textFocus,
                      enabled: !widget.sending,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: widget.ownChat
                            ? 'Write a message'
                            : 'Write a reply',
                        errorMaxLines: 4,
                        errorText: tooLong
                            ? 'Too long: ${number.format(length)} of '
                                  '${number.format(maxSupportChatMessageLength)} '
                                  'characters.'
                            : null,
                      ),
                    ),
                  ),
                  if (widget.sending)
                    const SizedBox.square(
                      dimension: AppSizes.tapTarget,
                      child: Center(
                        child: FitSpinner(semanticsLabel: 'Sending message'),
                      ),
                    )
                  else
                    IconButton.filled(
                      key: _key('send'),
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(AppSizes.tapTarget),
                        backgroundColor: colors.tertiary,
                        foregroundColor: colors.onTertiary,
                        disabledBackgroundColor: colors.surfaceContainerHighest,
                        disabledForegroundColor: colors.onSurfaceVariant,
                      ),
                      tooltip: _selectedFile == null
                          ? 'Send message'
                          : 'Preview attachment',
                      onPressed: _picking
                          ? null
                          : _selectedFile != null
                          ? _previewAttachment
                          : length == 0 || tooLong
                          ? null
                          : widget.onSend,
                      icon: const Icon(LucideIcons.arrowUp, size: 24),
                    ),
                ],
              );
            },
          ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            alignment: Alignment.topCenter,
            child: _trayOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: _AttachmentTray(
                      cameraAvailable: ref
                          .watch(supportChatAttachmentPickerProvider)
                          .supportsCamera,
                      onPick: canPick ? _pick : null,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _fileRow(SupportChatAttachmentDraft file) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.tertiaryContainer,
      borderRadius: AppRadius.large,
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpacing.md),
        child: Row(
          spacing: AppSpacing.sm,
          children: [
            Icon(
              file.details.isPdf
                  ? Icons.picture_as_pdf_outlined
                  : Icons.photo_outlined,
              color: colors.onTertiaryContainer,
            ),
            Expanded(
              child: TextButton(
                onPressed: _picking || widget.sending
                    ? null
                    : _previewAttachment,
                style: TextButton.styleFrom(
                  alignment: AlignmentDirectional.centerStart,
                  foregroundColor: colors.onTertiaryContainer,
                  padding: EdgeInsets.zero,
                ),
                child: Text(
                  file.details.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Remove attachment',
              onPressed: _picking
                  ? null
                  : () => setState(() => _selectedFile = null),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentTray extends StatelessWidget {
  const _AttachmentTray({required this.cameraAvailable, required this.onPick});

  final bool cameraAvailable;
  final ValueChanged<SupportChatAttachmentSource>? onPick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const options = [
      (
        source: SupportChatAttachmentSource.photos,
        label: 'Photos',
        icon: Icons.photo_library_outlined,
      ),
      (
        source: SupportChatAttachmentSource.camera,
        label: 'Camera',
        icon: Icons.photo_camera_outlined,
      ),
      (
        source: SupportChatAttachmentSource.pdf,
        label: 'PDF',
        icon: Icons.picture_as_pdf_outlined,
      ),
    ];
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.large,
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs),
        child: Row(
          spacing: AppSpacing.xxs,
          children: options.map((option) {
            final action =
                option.source == SupportChatAttachmentSource.camera &&
                    !cameraAvailable
                ? null
                : onPick;
            return Expanded(
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xxs,
                    vertical: AppSpacing.sm,
                  ),
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.medium,
                  ),
                ),
                onPressed: action == null ? null : () => action(option.source),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.xs,
                  children: [
                    if (action != null)
                      IconBadge(icon: option.icon)
                    else
                      SizedBox.square(
                        dimension: AppSizes.badge,
                        child: Icon(option.icon, size: AppSizes.icon),
                      ),
                    Text(option.label, textAlign: TextAlign.center),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
