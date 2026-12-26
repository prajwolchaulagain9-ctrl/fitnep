import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../model/support_chat/support_chat_attachment_draft.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/support_chat/support_chat_attachment_picker.dart';
import '../../../repo/support_chat/support_chat_voice_recorder.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../../theme/app_theme.dart';
import 'support_chat_file_card.dart';
import 'support_chat_quick_replies_sheet.dart';
import 'support_chat_quick_reply_chips.dart';
import 'support_chat_reply.dart';

class SupportChatComposer extends ConsumerStatefulWidget {
  const SupportChatComposer({
    required this.text,
    required this.ownChat,
    this.textOnly = false,
    this.sharesReplyWithDietitian = false,
    required this.viewerId,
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
  final bool textOnly;
  final bool sharesReplyWithDietitian;
  final String viewerId;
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
  bool _quickRepliesOpen = false;
  int? _quickReplyCursor;
  bool _picking = false;
  SupportChatVoiceRecorder? _recorder;
  late final AppLifecycleListener _lifecycle;
  Timer? _recordingTimer;
  bool _discardVoice = false;
  int _recordingSeconds = 0;
  SupportChatAttachmentDraft? _selectedFile;

  Key _key(String name) =>
      Key('${widget.ownChat ? 'client' : 'staff'}_chat_$name');

  @override
  void initState() {
    super.initState();
    _textFocus.addListener(_onTextFocus);
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _discardVoice = true;
        if (_recordingTimer != null) unawaited(_stopRecording(keep: false));
      },
    );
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
    _recordingTimer?.cancel();
    _lifecycle.dispose();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) unawaited(_closeRecorder(recorder));
    _textFocus.dispose();
    super.dispose();
  }

  void _onTextFocus() {
    if (_textFocus.hasFocus && (_trayOpen || _quickRepliesOpen)) {
      setState(() {
        _trayOpen = false;
        _quickRepliesOpen = false;
      });
    }
  }

  void _toggleTray() {
    setState(() {
      _trayOpen = !_trayOpen;
      _quickRepliesOpen = false;
    });
    if (_trayOpen) {
      _textFocus.unfocus();
    } else {
      _textFocus.requestFocus();
    }
  }

  bool _allowsPrivateQuickReplies(RouteSession? session) =>
      !widget.ownChat &&
      session?.uid == widget.viewerId &&
      session?.authorization.hasPermission('manage_own_quick_replies') == true;

  void _toggleQuickReplies() {
    final open = !_quickRepliesOpen;
    if (open) {
      final selection = widget.text.selection;
      _quickReplyCursor = selection.isValid ? selection.extentOffset : null;
      _textFocus.unfocus();
    }
    setState(() {
      _quickRepliesOpen = open;
      _trayOpen = false;
    });
  }

  Future<void> _browseQuickReplies() async {
    final reply = await pickSupportChatQuickReply(context, widget.viewerId);
    if (mounted && reply != null) _insertQuickReply(reply.text);
  }

  void _insertQuickReply(String text) {
    if (widget.sending ||
        _picking ||
        (!widget.ownChat &&
            !_allowsPrivateQuickReplies(
              ref.read(routeSessionProvider).asData?.value,
            ))) {
      return;
    }
    final draft = widget.text.text;
    final cursor = (_quickReplyCursor ?? draft.length).clamp(0, draft.length);
    final before = draft.substring(0, cursor);
    final after = draft.substring(cursor);
    final leading = before.isNotEmpty && !RegExp(r'\s$').hasMatch(before)
        ? ' '
        : '';
    final trailing = after.isNotEmpty && !after.startsWith(RegExp(r'\s'))
        ? ' '
        : '';
    final inserted = '$leading$text';
    widget.text.value = TextEditingValue(
      text: '$before$inserted$trailing$after',
      selection: TextSelection.collapsed(offset: cursor + inserted.length),
    );
    setState(() => _quickRepliesOpen = false);
    _textFocus.requestFocus();
  }

  Future<void> _pick(SupportChatAttachmentSource source) async {
    if (_picking || widget.sending) return;
    if (source == SupportChatAttachmentSource.camera) _textFocus.unfocus();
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

  Future<void> _startRecording() async {
    if (_picking || widget.sending) return;
    _textFocus.unfocus();
    final recorder = ref.read(supportChatVoiceRecorderProvider)();
    _recorder = recorder;
    _discardVoice = false;
    setState(() {
      _picking = true;
      _trayOpen = false;
    });
    try {
      await recorder.start();
      if (!mounted || _recorder != recorder) return;
      if (_discardVoice) {
        _recorder = null;
        await _closeRecorder(recorder);
        return;
      }
      _recordingSeconds = 0;
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() => _recordingSeconds = timer.tick);
        if (timer.tick >= supportChatVoiceLimit.inSeconds) {
          unawaited(_stopRecording());
        }
      });
    } catch (error) {
      if (_recorder == recorder) {
        _recorder = null;
        await _closeRecorder(recorder);
      }
      if (mounted && !_discardVoice) _voiceError(error);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _stopRecording({bool keep = true}) async {
    final recorder = _recorder;
    if (_picking || recorder == null) return;
    _recordingTimer?.cancel();
    setState(() => _picking = true);
    try {
      if (!keep) return;
      final draft = await recorder.finish();
      if (mounted && !_discardVoice) setState(() => _selectedFile = draft);
    } catch (error) {
      if (mounted && !_discardVoice) _voiceError(error);
    } finally {
      if (_recorder == recorder) {
        _recorder = null;
        await _closeRecorder(recorder);
      }
      if (mounted) {
        setState(() {
          _recordingTimer = null;
          _picking = false;
        });
      }
    }
  }

  Future<void> _closeRecorder(SupportChatVoiceRecorder recorder) async {
    try {
      await recorder.dispose();
    } catch (_) {
      // The capture has ended already, even if its platform session vanished.
    }
  }

  void _voiceError(Object error) {
    ScaffoldMessenger.of(context).showMessage(
      error is FormatException
          ? error.message
          : 'Could not record a voice message. Please try again.',
      tone: FitTone.danger,
    );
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
    final canUseQuickReplies =
        widget.ownChat ||
        _allowsPrivateQuickReplies(
          ref.watch(routeSessionProvider).asData?.value,
        );
    final colors = Theme.of(context).colorScheme;
    final cameraAvailable = ref
        .watch(supportChatAttachmentPickerProvider)
        .supportsCamera;
    ButtonStyle shortcutStyle({bool active = false}) => IconButton.styleFrom(
      minimumSize: const Size.square(AppSizes.tapTarget),
      shape: const CircleBorder(),
      side: BorderSide(color: colors.outlineVariant),
      backgroundColor: active
          ? colors.primaryContainer
          : colors.surfaceContainerLow,
      foregroundColor: active ? colors.primary : colors.onSurfaceVariant,
      disabledBackgroundColor: colors.surfaceContainerLow,
      disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
    );
    return PopScope(
      canPop:
          !_trayOpen &&
          !(_quickRepliesOpen && canUseQuickReplies) &&
          _recordingTimer == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_recordingTimer != null) {
          unawaited(_stopRecording(keep: false));
        } else if (_trayOpen || _quickRepliesOpen) {
          setState(() {
            _trayOpen = false;
            _quickRepliesOpen = false;
          });
        }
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
          if (widget.sharesReplyWithDietitian)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                'Replies to the current escalation are shared with your dietitian.',
                style: Theme.of(context).textTheme.bodySmall,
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
          if (_recordingTimer != null)
            _recordingControls()
          else ...[
            if (canUseQuickReplies) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  expanded: _quickRepliesOpen,
                  child: TextButton.icon(
                    onPressed: canPick ? _toggleQuickReplies : null,
                    icon: const Icon(Icons.quickreply_outlined),
                    label: const Text('Quick replies'),
                  ),
                ),
              ),
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.fast,
                alignment: Alignment.topCenter,
                child: _quickRepliesOpen
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: widget.ownChat
                            ? SupportChatClientPrompts(
                                onInsert: canPick ? _insertQuickReply : null,
                              )
                            : SupportChatQuickReplyChips(
                                viewerId: widget.viewerId,
                                onInsert: canPick ? _insertQuickReply : null,
                                onBrowse: canPick ? _browseQuickReplies : null,
                              ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
            ValueListenableBuilder(
              valueListenable: widget.text,
              builder: (context, value, _) {
                final length = supportChatMessageLength(value.text);
                final tooLong = length > maxSupportChatMessageLength;
                final emptyDraft = length == 0 && _selectedFile == null;
                final showMic =
                    !widget.textOnly && supportsChatRecording && emptyDraft;
                return Row(
                  crossAxisAlignment: tooLong
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.end,
                  spacing: AppSpacing.xs,
                  children: [
                    if (!widget.textOnly)
                      IconButton.filledTonal(
                        key: _key('attachments'),
                        tooltip: _trayOpen ? 'Show keyboard' : 'Add attachment',
                        isSelected: _trayOpen,
                        onPressed: canPick ? _toggleTray : null,
                        style: shortcutStyle(active: _trayOpen),
                        icon: const Icon(Icons.add_rounded),
                        selectedIcon: const Icon(Icons.keyboard_alt_outlined),
                      ),
                    Expanded(child: _messageField(tooLong ? length : null)),
                    if (!widget.textOnly &&
                        cameraAvailable &&
                        emptyDraft &&
                        !widget.sending)
                      IconButton.filledTonal(
                        key: _key('camera'),
                        tooltip: 'Take a photo',
                        onPressed: canPick
                            ? () => _pick(SupportChatAttachmentSource.camera)
                            : null,
                        style: shortcutStyle(),
                        icon: const Icon(Icons.photo_camera_outlined),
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
                        key: _key(showMic ? 'record' : 'send'),
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(AppSizes.tapTarget),
                          shape: const CircleBorder(),
                          backgroundColor: AppTheme.filledButton(colors),
                          foregroundColor: colors.onPrimary,
                          disabledBackgroundColor:
                              colors.surfaceContainerHighest,
                          disabledForegroundColor: colors.onSurfaceVariant,
                        ),
                        tooltip: showMic
                            ? 'Record voice message'
                            : _selectedFile == null
                            ? 'Send message'
                            : 'Preview attachment',
                        onPressed: _picking
                            ? null
                            : _selectedFile != null
                            ? _previewAttachment
                            : showMic
                            ? _startRecording
                            : length == 0 || tooLong
                            ? null
                            : widget.onSend,
                        icon: Icon(
                          showMic ? LucideIcons.mic : Icons.send_rounded,
                          size: AppSizes.icon,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppMotion.fast,
            alignment: Alignment.topCenter,
            child: _trayOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: _AttachmentTray(
                      cameraAvailable: cameraAvailable,
                      onPick: canPick ? _pick : null,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _messageField(int? invalidLength) {
    final colors = Theme.of(context).colorScheme;
    OutlineInputBorder rounded(Color color, {double width = 1}) =>
        AppTheme.fieldBorder(color, width: width, borderRadius: AppRadius.hero);
    String? error;
    if (invalidLength != null) {
      final number = NumberFormat.decimalPattern();
      error =
          'Too long: ${number.format(invalidLength)} of '
          '${number.format(maxSupportChatMessageLength)} characters.';
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppSizes.tapTarget),
      child: TextField(
        key: _key('input'),
        controller: widget.text,
        focusNode: _textFocus,
        enabled: !widget.sending && !_picking,
        minLines: 1,
        maxLines: 4,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: widget.ownChat ? 'Write a message' : 'Write a reply',
          hintMaxLines: 1,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          enabledBorder: rounded(colors.outline),
          focusedBorder: rounded(colors.primary, width: 2),
          disabledBorder: rounded(colors.outlineVariant),
          errorBorder: rounded(colors.error),
          focusedErrorBorder: rounded(colors.error, width: 2),
          errorMaxLines: 4,
          errorText: error,
        ),
      ),
    );
  }

  Widget _recordingControls() {
    final colors = Theme.of(context).colorScheme;
    final seconds = _recordingSeconds.toString().padLeft(2, '0');
    return Row(
      spacing: AppSpacing.sm,
      children: [
        IconButton(
          tooltip: 'Discard recording',
          onPressed: _picking ? null : () => _stopRecording(keep: false),
          icon: const Icon(Icons.close_rounded),
        ),
        Expanded(
          child: Text(
            'Recording · 0:$seconds',
            style: TextStyle(color: colors.error),
          ),
        ),
        FilledButton.tonalIcon(
          onPressed: _picking ? null : _stopRecording,
          icon: const Icon(Icons.stop_rounded),
          label: const Text('Stop'),
        ),
      ],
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
              supportChatAttachmentIcon(file.details),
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
                  file.details.isVoice
                      ? file.details.label
                      : file.details.fileName,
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
        label: 'Files',
        icon: Icons.insert_drive_file_outlined,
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
