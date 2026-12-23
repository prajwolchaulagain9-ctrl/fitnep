import 'client_meals.dart';

enum MealPhotoReviewStatus { pending, reviewed }

class MealPhotoReview {
  const MealPhotoReview({
    required this.clientId,
    required this.photoId,
    required this.recordedAt,
    required this.meal,
    required this.status,
  });

  factory MealPhotoReview.fromJson(Object? json) {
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
}

typedef MealPhotoReviewPage = ({
  List<MealPhotoReview> reviews,
  Map<String, String> clients,
  String? nextCursor,
});
