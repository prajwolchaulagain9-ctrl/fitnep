/// The longest message the server accepts, counted as the server does: in
/// Unicode code points after trimming, so one emoji can count more than once.
const maxSupportChatMessageLength = 2000;

int supportChatMessageLength(String text) => text.trim().runes.length;

/// One message of a client's Support Chat, as the API returns it. The server
/// decides the order and which messages the reader may see.
class SupportChatMessage {
  const SupportChatMessage({
    required this.id,
    required this.senderId,
    required this.fromClient,
    required this.senderName,
    required this.createdAt,
    this.text,
    this.photoRecordId,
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
      if (createdAt != null && (text is String || recordId is String)) {
        return SupportChatMessage(
          id: id,
          senderId: senderId,
          fromClient: role == 'client',
          senderName: senderName,
          createdAt: createdAt,
          text: text is String ? text : null,
          photoRecordId: recordId is String ? recordId : null,
        );
      }
    }
    throw const FormatException('Invalid Support Chat message.');
  }

  final String id;
  final String senderId;
  final bool fromClient;
  final String senderName;
  final DateTime createdAt;

  /// The message text, or null for a meal photo.
  final String? text;

  /// The meal-photo record this message shows, or null for text.
  final String? photoRecordId;
}

/// Messages oldest first; [nextBefore] is the opaque cursor for older ones.
typedef SupportChatPage = ({
  List<SupportChatMessage> messages,
  String? nextBefore,
});

/// Whether the chat is open and whether this reader may send messages now.
typedef SupportChatAccess = ({bool unlocked, bool canSend});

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
  other,
}

class SupportChatFailure implements Exception {
  const SupportChatFailure(this.kind, this.message);

  final SupportChatFailureKind kind;
  final String message;

  @override
  String toString() => message;
}
