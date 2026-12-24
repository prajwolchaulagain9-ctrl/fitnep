import 'dart:typed_data';

import 'support_chat_message.dart';

const maxSupportChatAttachmentBytes = 5 * 1024 * 1024;

/// The same bytes and request ID are kept until this selection is sent or removed.
class SupportChatAttachmentDraft {
  SupportChatAttachmentDraft({
    required String fileName,
    required String contentType,
    required Uint8List bytes,
    required this.requestId,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
       details = SupportChatAttachment(
         fileName: fileName,
         contentType: contentType,
         sizeBytes: bytes.length,
       );

  final SupportChatAttachment details;
  final Uint8List bytes;
  final String requestId;
}
