/// One client whose submitted intake waits for the dietitian's review, from
/// `GET /dietitian/pending-intake-reviews`. It never holds intake answers.
class PendingIntakeReview {
  const PendingIntakeReview({
    required this.clientId,
    required this.clientName,
    required this.submittedAt,
    required this.version,
  });

  factory PendingIntakeReview.fromJson(Map<String, dynamic> json) =>
      PendingIntakeReview(
        clientId: json['client_id'] as String,
        clientName: json['client_name'] as String,
        submittedAt: DateTime.parse(json['submitted_at'] as String),
        version: json['version'] as int,
      );

  final String clientId;
  final String clientName;
  final DateTime submittedAt;

  /// 1 for the first submission; higher when the client sent changes.
  final int version;
}

/// One page of the list, longest waiting first.
typedef PendingIntakeReviewPage = ({
  List<PendingIntakeReview> reviews,
  String? nextCursor,
});
