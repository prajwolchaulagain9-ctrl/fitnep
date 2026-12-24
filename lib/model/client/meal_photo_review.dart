import 'client_meals.dart';

enum MealPhotoReviewStatus { pending, reviewed }

enum MealPhotoRating {
  onTrack('on_track', 'On track'),
  needsImprovement('needs_improvement', 'Needs improvement');

  const MealPhotoRating(this.value, this.label);
  final String value;
  final String label;
}

class MealPhotoFeedback {
  const MealPhotoFeedback({
    required this.rating,
    required this.comment,
    required this.authorName,
    required this.reviewedAt,
  });

  factory MealPhotoFeedback.fromJson(Object? json) {
    if (json case {
      'rating': final String rating,
      'comment': final String comment,
      'author_name': final String author,
      'reviewed_at': final String reviewed,
    }) {
      final value = MealPhotoRating.values
          .where((value) => value.value == rating)
          .firstOrNull;
      final time = DateTime.tryParse(reviewed);
      if (value != null && time != null) {
        return MealPhotoFeedback(
          rating: value,
          comment: comment,
          authorName: author,
          reviewedAt: time,
        );
      }
    }
    throw const FormatException('Invalid meal photo feedback.');
  }

  final MealPhotoRating rating;
  final String comment;
  final String authorName;
  final DateTime reviewedAt;
}

class MealPhotoReview {
  const MealPhotoReview({
    required this.clientId,
    required this.photoId,
    required this.recordedAt,
    required this.meal,
    required this.status,
    this.feedback,
  });

  factory MealPhotoReview.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Invalid meal photo review.');
    if (json
        case {
          'client_id': final String clientId,
          'photo_id': final String photoId,
          'recorded_at': final String recorded,
          'meal': final meal,
          'status': final String status,
        }
        when clientId.isNotEmpty && photoId.isNotEmpty) {
      final time = DateTime.tryParse(recorded);
      final state = MealPhotoReviewStatus.values
          .where((value) => value.name == status)
          .firstOrNull;
      if (time != null &&
          state != null &&
          (meal == null || meal is Map<String, dynamic>)) {
        return MealPhotoReview(
          clientId: clientId,
          photoId: photoId,
          recordedAt: time,
          meal: meal is Map<String, dynamic>
              ? scheduledMealIdentityFromJson(meal)
              : null,
          status: state,
          feedback: json['feedback'] == null
              ? null
              : MealPhotoFeedback.fromJson(json['feedback']),
        );
      }
    }
    throw const FormatException('Invalid meal photo review.');
  }

  final String clientId;
  final String photoId;
  final DateTime recordedAt;
  final ScheduledMealIdentity? meal;
  final MealPhotoReviewStatus status;
  final MealPhotoFeedback? feedback;
}

typedef MealPhotoReviewPage = ({
  List<MealPhotoReview> reviews,
  Map<String, String> clients,
  String? nextCursor,
});
