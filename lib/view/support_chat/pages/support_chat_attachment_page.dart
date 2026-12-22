import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../model/support_chat/support_chat_attachment_draft.dart';
import '../../../model/support_chat/support_chat_message.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/photo_preview.dart';
import '../widgets/support_chat_file_card.dart';
import '../widgets/support_chat_voice_player.dart';

typedef SendChatAttachment = Future<void> Function(
  void Function(double) progress,
);

/// Previews an attachment from memory. Downloaded files are fetched again
/// whenever the app returns to this page from the background.
class SupportChatAttachmentPage extends StatefulWidget {
  const SupportChatAttachmentPage({
    required this.attachment,
    required this.load,
    this.onSend,
    super.key,
  });

  final SupportChatAttachment attachment;
  final Future<Uint8List> Function() load;
  final SendChatAttachment? onSend;

  @override
  State<SupportChatAttachmentPage> createState() =>
      _SupportChatAttachmentPageState();
}

class _SupportChatAttachmentPageState extends State<SupportChatAttachmentPage> {
  late Future<Uint8List> _file = Future.sync(widget.load);
  AppLifecycleListener? _lifecycle;
  bool _sending = false;
  double? _progress;
  String? _sendError;

  bool get _draft => widget.onSend != null;

  @override
  void initState() {
    super.initState();
    if (!_draft) _lifecycle = AppLifecycleListener(onResume: _reload);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _reload() => setState(() => _file = Future.sync(widget.load));

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _progress = null;
      _sendError = null;
    });
    try {
      await widget.onSend!((progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _sendError = friendlyErrorMessage(
            error,
            action: 'send the attachment',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.attachment;
    final size = details.sizeBytes < 1024
        ? '${details.sizeBytes} B'
        : '${NumberFormat('0.#').format(details.sizeBytes / 1024)} KiB';
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: FitAppBar.form(
          title: details.isVoice
              ? (_draft ? 'Preview voice message' : 'Voice message')
              : (_draft ? 'Preview attachment' : 'Chat attachment'),
          onClose: _sending ? null : () => Navigator.of(context).pop(),
        ),
        body: FitPageBody(
          child: Padding(
            padding: AppLayout.pagePadding,
            child: FutureBuilder<Uint8List>(
              future: _file,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const FitLoadingState(label: 'Opening attachment');
                }
                if (snapshot.hasError) {
                  return FitErrorState(
                    title: 'Could not open the attachment',
                    message: friendlyErrorMessage(
                      snapshot.error!,
                      action: 'open the attachment',
                    ),
                    onRetry: _reload,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: IconBadge(
                        icon: supportChatAttachmentIcon(details),
                      ),
                      title: Text(
                        details.isVoice ? details.label : details.fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        details.isVoice ? size : '${details.label} · $size',
                      ),
                    ),
                    Expanded(child: _preview(snapshot.requireData)),
                    if (_sending)
                      LinearProgressIndicator(
                        value: _progress,
                        semanticsLabel: 'Uploading attachment',
                      ),
                    if (_sendError case final error?) FitErrorText(error),
                    if (_draft)
                      FilledButton.icon(
                        onPressed: _sending ? null : _send,
                        icon: const Icon(Icons.send_rounded),
                        label: Text(
                          _sending
                              ? 'Sending attachment…'
                              : _sendError == null
                              ? (details.isVoice
                                    ? 'Send voice message'
                                    : 'Send attachment')
                              : 'Retry upload',
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _preview(Uint8List bytes) {
    if (widget.attachment.isVoice) {
      return SupportChatVoicePlayer(key: ObjectKey(bytes), bytes: bytes);
    }
    if (widget.attachment.isText) {
      try {
        final text = utf8.decode(bytes);
        return SingleChildScrollView(
          child: FitCard(child: SelectableText(text)),
        );
      } on FormatException {
        return const Center(
          child: FitErrorText('This text file is not valid UTF-8.'),
        );
      }
    }
    if (!widget.attachment.isPdf) {
      return Center(
        child: PhotoPreview(
          key: ObjectKey(bytes),
          bytes: bytes,
          semanticLabel: widget.attachment.fileName,
        ),
      );
    }
    return ClipRRect(
      borderRadius: AppRadius.large,
      child: PdfViewer.data(
        bytes,
        key: ObjectKey(bytes),
        sourceName: 'chat-attachment-${identityHashCode(bytes)}',
        maxSizeToCacheOnMemory: maxSupportChatAttachmentBytes,
        params: PdfViewerParams(
          backgroundColor: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest,
          errorBannerBuilder: (_, _, _, _) =>
              const Center(child: Text('Could not preview this PDF.')),
        ),
      ),
    );
  }
}
