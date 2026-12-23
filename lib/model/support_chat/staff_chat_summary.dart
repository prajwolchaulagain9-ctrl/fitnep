typedef StaffChatPreview = ({String text, bool fromStaff, DateTime createdAt});

/// The authorized inbox projection for one assigned client's conversation.
class StaffChatSummary {
  const StaffChatSummary({required this.unreadCount, this.latest});

  factory StaffChatSummary.fromJson(Map<Object?, Object?> json) {
    final unread = json['unread_count'];
    if (unread is! int || unread < 0) {
      throw const FormatException('Invalid Support Chat unread count.');
    }
    final latest = json['latest'];
    if (latest == null) return StaffChatSummary(unreadCount: unread);
    if (latest
        case {
          'preview': final String text,
          'sender_role': final String role,
          'created_at': final String created,
        }
        when role == 'staff' || role == 'client') {
      final createdAt = DateTime.tryParse(created);
      if (createdAt != null && text.trim().isNotEmpty) {
        return StaffChatSummary(
          unreadCount: unread,
          latest: (
            text: text,
            fromStaff: role == 'staff',
            createdAt: createdAt,
          ),
        );
      }
    }
    throw const FormatException('Invalid Support Chat preview.');
  }

  /// Null means the server returned an unread indicator without an exact count.
  final int? unreadCount;
  final StaffChatPreview? latest;
}
