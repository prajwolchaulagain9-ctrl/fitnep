/// The longest message the server accepts, counted as the server does: in
/// Unicode code points after trimming, so one emoji can count more than once.
const maxSupportChatMessageLength = 2000;

int supportChatMessageLength(String text) => text.trim().runes.length;

/// File metadata from chat history. Access to the file uses the message ID.
class SupportChatAttachment {
  const SupportChatAttachment({
    required this.fileName,
    required this.contentType,
    required this.sizeBytes,
  });

  factory SupportChatAttachment.fromJson(Object? json) {
    if (json
        case {
          'file_name': final String fileName,
          'content_type': final String contentType,
          'size_bytes': final int sizeBytes,
        }
        when fileName.trim().isNotEmpty &&
            contentType.trim().isNotEmpty &&
            sizeBytes > 0) {
      return SupportChatAttachment(
        fileName: fileName,
        contentType: contentType,
        sizeBytes: sizeBytes,
      );
    }
    throw const FormatException('Invalid Support Chat attachment.');
  }

  final String fileName;
  final String contentType;
  final int sizeBytes;

  bool get isPdf => contentType == 'application/pdf';
  bool get isImage => contentType.startsWith('image/');
  bool get isText => contentType == 'text/plain';
  bool get isVoice => contentType == 'audio/wav';

  String get label => switch (contentType) {
    'application/pdf' => 'PDF',
    'text/plain' => 'Text file',
    'audio/wav' => 'Voice message',
    _ => isImage ? 'Photo' : 'File',
  };
}

/// The original message as quoted in a reply, projected by the server.
class SupportChatReplyQuote {
  const SupportChatReplyQuote({
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.excerpt,
  });

  factory SupportChatReplyQuote.fromMessage(SupportChatMessage message) =>
      SupportChatReplyQuote(
        messageId: message.id,
        senderId: message.senderId,
        senderName: message.senderName,
        excerpt:
            message.text ??
            (message.attachment?.isVoice == true
                ? 'Voice message'
                : message.attachment?.fileName) ??
            'Meal photo',
      );

  static SupportChatReplyQuote? tryParse(Object? value) => switch (value) {
    {
      'message_id': final String id,
      'sender_id': final String sender,
      'sender_name': final String name,
      'excerpt': final String excerpt,
    } =>
      SupportChatReplyQuote(
        messageId: id,
        senderId: sender,
        senderName: name,
        excerpt: excerpt,
      ),
    _ => null,
  };

  final String messageId;
  final String senderId;
  final String senderName;
  final String excerpt;
}

/// One message of a client's Support Chat, as the API returns it. The server
/// decides the order and which messages the reader may see.
class SupportChatMessage {
  const SupportChatMessage({
    required this.id,
    required this.senderId,
    required this.fromClient,
    this.fromDietitian = false,
    required this.senderName,
    required this.createdAt,
    this.text,
    this.photoRecordId,
    this.attachment,
    this.replyTo,
    this.seenByRecipient = false,
    this.editedAt,
  });

  /// Throws a [FormatException] when a required field is missing.
  factory SupportChatMessage.fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'sender_id': final String senderId,
      'sender_role': final String role,
      'sender_name': final String senderName,
      'created_at': final String created,
    }) {
      final createdAt = DateTime.tryParse(created);
      final text = json['type'] == 'text' ? json['text'] : null;
      final photo = json['type'] == 'meal_photo' ? json['photo'] : null;
      final recordId = photo is Map ? photo['record_id'] : null;
      final attachment = json['type'] == 'attachment'
          ? SupportChatAttachment.fromJson(json['attachment'])
          : null;
      if (createdAt != null &&
          (text is String || recordId is String || attachment != null)) {
        return SupportChatMessage(
          id: id,
          senderId: senderId,
          fromClient: role == 'client',
          fromDietitian: role == 'dietitian',
          senderName: senderName,
          createdAt: createdAt,
          text: text is String ? text : null,
          photoRecordId: recordId is String ? recordId : null,
          attachment: attachment,
          replyTo: SupportChatReplyQuote.tryParse(json['reply_to']),
          editedAt: switch (json['edited_at']) {
            final String edited => DateTime.tryParse(edited),
            _ => null,
          },
          seenByRecipient: json['seen_by_recipient'] == true,
        );
      }
    }
    throw const FormatException('Invalid Support Chat message.');
  }

  final String id;
  final String senderId;
  final bool fromClient;
  final bool fromDietitian;
  final String senderName;
  final DateTime createdAt;
  final DateTime? editedAt;

  /// The message text, if this is a text message.
  final String? text;

  /// The meal-photo record this message shows, or null for text.
  final String? photoRecordId;

  /// A general chat attachment. Tracked meal photos use [photoRecordId].
  final SupportChatAttachment? attachment;
  final SupportChatReplyQuote? replyTo;
  final bool seenByRecipient;

  SupportChatMessage withoutQuote() => SupportChatMessage(
    id: id,
    senderId: senderId,
    fromClient: fromClient,
    fromDietitian: fromDietitian,
    senderName: senderName,
    createdAt: createdAt,
    text: text,
    photoRecordId: photoRecordId,
    attachment: attachment,
    seenByRecipient: seenByRecipient,
    editedAt: editedAt,
  );
}

/// Messages oldest first; [nextBefore] is the opaque cursor for older ones.
typedef SupportChatPage = ({
  List<SupportChatMessage> messages,
  String? nextBefore,
  int visibilityRevision,
});

typedef SupportChatReceipts = ({
  Set<String> seen,
  Set<String> read,
  bool hasNewMessages,
  bool historyChanged,
});

/// Whether the chat is open and whether this reader may send messages now.
typedef SupportChatAccess = ({
  bool unlocked,
  bool canSend,

  /// The client shares under earlier wording and must agree again before
  /// their dietitian sees anything.
  bool consentUpdateRequired,
});

enum SupportChatFailureKind {
  /// The client's first diet plan is not published yet.
  locked,

  /// Not on the care team, or the client does not share Support Chat.
  accessDenied,

  /// The client's own Share Support Chat is off: they can read, not send.
  sharingOff,

  /// Escalation failed: invalid assignment, missing dietitian, duplicate,
  /// or notification failure.
  escalationFailed,
  sessionExpired,
  messageRemoved,
  other,
}

class SupportChatFailure implements Exception {
  const SupportChatFailure(
    this.kind,
    this.message, {
    this.canQueueOffline = false,
  });

  final SupportChatFailureKind kind;
  final String message;
  final bool canQueueOffline;

  @override
  String toString() => message;
}
