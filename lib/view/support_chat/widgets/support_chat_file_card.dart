import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/support_chat/support_chat_message.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import 'support_chat_reply.dart';

IconData supportChatAttachmentIcon(SupportChatAttachment attachment) =>
    switch (attachment.contentType) {
      'application/pdf' => Icons.picture_as_pdf_outlined,
      'audio/wav' => Icons.play_arrow_rounded,
      _ =>
        attachment.isImage
            ? Icons.photo_outlined
            : Icons.insert_drive_file_outlined,
    };

/// Document metadata is visible immediately. File bytes use the protected
/// attachment route when a document is opened or a photo appears on screen.
class SupportChatFileCard extends StatelessWidget {
  const SupportChatFileCard({
    required this.attachment,
    required this.onOpen,
    this.inOwnBubble = false,
    super.key,
  });

  final SupportChatAttachment attachment;
  final VoidCallback onOpen;
  final bool inOwnBubble;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = attachment.sizeBytes;
    final format = NumberFormat('0.#');
    final size = switch (bytes) {
      < 1024 => '$bytes B',
      < 1024 * 1024 => '${format.format(bytes / 1024)} KiB',
      _ => '${format.format(bytes / (1024 * 1024))} MiB',
    };
    return Material(
      color: supportChatPanelColor(context, inOwnBubble: inOwnBubble),
      borderRadius: AppRadius.medium,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: AppLayout.panelPadding,
          child: Row(
            spacing: AppSpacing.md,
            children: [
              IconBadge(icon: supportChatAttachmentIcon(attachment)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      attachment.isVoice
                          ? attachment.label
                          : attachment.fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      attachment.isVoice
                          ? 'Listen to recording'
                          : '$size · ${attachment.label}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SupportChatInlinePhoto extends StatefulWidget {
  const SupportChatInlinePhoto({
    required this.fileName,
    required this.load,
    required this.onOpen,
    super.key,
  });

  final String fileName;
  final Future<Uint8List> Function() load;
  final VoidCallback onOpen;

  @override
  State<SupportChatInlinePhoto> createState() => _SupportChatInlinePhotoState();
}

class _SupportChatInlinePhotoState extends State<SupportChatInlinePhoto> {
  late final Future<MemoryImage> _photo = _load();
  MemoryImage? _image;

  Future<MemoryImage> _load() async {
    final bytes = await widget.load();
    final image = MemoryImage(bytes);
    if (mounted) _image = image;
    return image;
  }

  @override
  void dispose() {
    _image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Open ${widget.fileName}',
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: AppRadius.medium,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: FutureBuilder<MemoryImage>(
            future: _photo,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(child: Icon(Icons.photo_outlined));
              }
              final image = snapshot.data;
              return image == null
                  ? const Center(
                      child: FitSpinner(semanticsLabel: 'Loading photo'),
                    )
                  : Image(
                      image: image,
                      fit: BoxFit.contain,
                      semanticLabel: widget.fileName,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Icon(Icons.photo_outlined)),
                    );
            },
          ),
        ),
      ),
    ),
  );
}
