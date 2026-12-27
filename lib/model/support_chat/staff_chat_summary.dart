typedef StaffChatPreview = ({
  String text,
  String senderRole,
  DateTime createdAt,
});

/// The authorized inbox projection for one assigned client's conversation.
class StaffChatSummary {
  const StaffChatSummary({
    required this.unreadCount,
    this.latest,
    this.archived = false,
    this.muted = false,
  });

  factory StaffChatSummary.fromJson(Map<Object?, Object?> json) {
    final unread = json['unread_count'];
    if (unread is! int || unread < 0) {
      throw const FormatException('Invalid Support Chat unread count.');
    }
    final preferences = json['preferences'];
    final archived = preferences is Map && preferences['archived'] == true;
    final muted = preferences is Map && preferences['muted'] == true;
    final latest = json['latest'];
    if (latest == null) {
      return StaffChatSummary(
        unreadCount: unread,
        archived: archived,
        muted: muted,
      );
    }
    if (latest
        case {
          'preview': final String text,
          'sender_role': final String role,
          'created_at': final String created,
        }
        when role == 'staff' || role == 'client' || role == 'dietitian') {
      final createdAt = DateTime.tryParse(created);
      if (createdAt != null && text.trim().isNotEmpty) {
        return StaffChatSummary(
          unreadCount: unread,
          archived: archived,
          muted: muted,
          latest: (text: text, senderRole: role, createdAt: createdAt),
        );
      }
    }
    throw const FormatException('Invalid Support Chat preview.');
  }

  /// Null means the server returned an unread indicator without an exact count.
  final int? unreadCount;
  final StaffChatPreview? latest;
  final bool archived;
  final bool muted;
}
