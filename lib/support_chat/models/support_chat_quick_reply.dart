const maxQuickReplyTitleLength = 80;

class SupportChatQuickReply {
  const SupportChatQuickReply({
    required this.id,
    required this.title,
    required this.text,
    required this.revision,
  });

  factory SupportChatQuickReply.fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'title': final String title,
          'text': final String text,
          'revision': final int revision,
        }
        when RegExp(r'^[a-f0-9]{64}$').hasMatch(id) &&
            title.trim().isNotEmpty &&
            text.trim().isNotEmpty &&
            revision > 0) {
      return SupportChatQuickReply(
        id: id,
        title: title,
        text: text,
        revision: revision,
      );
    }
    throw const FormatException('Invalid saved quick reply.');
  }

  final String id;
  final String title;
  final String text;
  final int revision;
}
