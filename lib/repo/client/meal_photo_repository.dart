import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../model/client/meal_photo.dart';
import '../../model/client/meal_photo_review.dart';
import '../shared/api_client.dart';
import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';

final mealPhotoRepositoryProvider = Provider<MealPhotoRepository>(
  (ref) => MealPhotoRepository(ref.watch(apiClientProvider).dio),
);

class MealPhotoRepository {
  MealPhotoRepository(this._dio);

  final Dio _dio;

  /// Pass the same [upload] again to safely retry this upload.
  Future<MealPhoto> upload(String clientId, MealPhotoUpload upload) =>
      _request(() async {
        final response = await _dio.post<Object?>(
          '${_photoPath(clientId)}/scheduled',
          data: upload.bytes,
          options: Options(
            contentType: upload.format.contentType,
            extra: {ApiClient.expectedAccountUid: clientId},
            headers: {
              'X-FitNep-Upload-Id': upload.id,
              'X-FitNep-Scheduled-Meal': jsonEncode(upload.meal.toJson()),
            },
          ),
        );
        final photo = MealPhoto.fromJson(_data(response.data)['record']);
        if (photo.meal != upload.meal || photo.format != upload.format) {
          throw const FormatException('Meal photo does not match the upload.');
        }
        return photo;
      }, action: 'upload the meal photo');

  Future<MealPhotoPage> list(
    String clientId, {
    String? after,
    String? viewerId,
  }) => _request(() async {
    final response = await _dio.get<Object?>(
      _photoPath(clientId),
      queryParameters: {'after': ?after},
      options: Options(extra: {ApiClient.expectedAccountUid: ?viewerId}),
    );
    final data = _data(response.data);
    final records = data['records'];
    final nextCursor = data['next_cursor'];
    if (records is! List ||
        (nextCursor != null &&
            (nextCursor is! String ||
                nextCursor.isEmpty ||
                nextCursor == after))) {
      throw const FormatException('Invalid meal photo page.');
    }
    return (
      records: List<MealPhoto>.unmodifiable(records.map(MealPhoto.fromJson)),
      nextCursor: nextCursor as String?,
    );
  }, action: 'load meal photos');

  Future<MealPhotoReviewPage> reviewQueue({
    required String viewerId,
    String? clientId,
    String? uploadDate,
    MealPhotoReviewStatus? status,
    String? after,
  }) => _request(() async {
    final response = await _dio.get<Object?>(
      'staff/meal-photo-reviews',
      queryParameters: {
        'client_id': ?clientId,
        'date': ?uploadDate,
        'status': ?status?.name,
        'after': ?after,
      },
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final data = _data(response.data);
    final rawReviews = data['reviews'];
    final rawClients = data['clients'];
    final cursor = data['next_cursor'];
    if (rawReviews is! List ||
        rawClients is! List ||
        (cursor != null &&
            (cursor is! String || cursor.isEmpty || cursor == after))) {
      throw const FormatException('Invalid meal photo review queue.');
    }
    final clients = <String, String>{};
    for (final client in rawClients) {
      if (client case {'id': final String id, 'name': final String name}
          when id.isNotEmpty) {
        clients[id] = name;
      } else {
        throw const FormatException('Invalid meal photo review client.');
      }
    }
    final reviews = rawReviews.map(MealPhotoReview.fromJson).toList();
    if (reviews.any(
      (review) =>
          !clients.containsKey(review.clientId) ||
          (clientId != null && review.clientId != clientId) ||
          (status != null && review.status != status),
    )) {
      throw const FormatException('Unexpected meal photo review.');
    }
    return (reviews: reviews, clients: clients, nextCursor: cursor as String?);
  }, action: 'load the meal photo review queue');

  Future<MealPhotoReview> review(
    String clientId,
    String photoId, {
    required String viewerId,
  }) => _request(() async {
    final response = await _dio.get<Object?>(
      '${_photoPath(clientId, photoId)}/review',
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    return _review(response.data, clientId, photoId);
  }, action: 'load meal photo feedback');

  Future<MealPhotoReview> submitReview(
    String clientId,
    String photoId, {
    required String viewerId,
    required MealPhotoRating rating,
    required String comment,
  }) => _request(() async {
    final response = await _dio.put<Object?>(
      '${_photoPath(clientId, photoId)}/review',
      data: {'rating': rating.value, 'comment': comment},
      options: Options(extra: {ApiClient.expectedAccountUid: viewerId}),
    );
    final review = _review(response.data, clientId, photoId);
    if (review.feedback == null ||
        review.status != MealPhotoReviewStatus.reviewed) {
      throw const FormatException('Meal photo feedback was not confirmed.');
    }
    return review;
  }, action: 'send meal photo feedback');

  Future<List<MealPhotoReview>> ownFeedback(
    String clientId, {
    String? photoId,
    String? date,
  }) => _request(() async {
    final response = await _dio.get<Object?>(
      'clients/${Uri.encodeComponent(clientId)}/meal-photo-feedback',
      queryParameters: {'photo_id': ?photoId, 'date': ?date},
      options: Options(extra: {ApiClient.expectedAccountUid: clientId}),
    );
    final data = _data(response.data)['reviews'];
    if (data is! List) {
      throw const FormatException('Invalid meal photo feedback.');
    }
    final reviews = data.map(MealPhotoReview.fromJson).toList();
    if (reviews.any(
      (item) =>
          item.clientId != clientId ||
          item.feedback == null ||
          item.status != MealPhotoReviewStatus.reviewed ||
          (photoId != null && item.photoId != photoId) ||
          (date != null && item.meal?.scheduledDate != date),
    )) {
      throw const FormatException('Unexpected meal photo feedback.');
    }
    return reviews;
  }, action: 'load meal photo feedback');

  MealPhotoReview _review(Object? payload, String clientId, String photoId) {
    final review = MealPhotoReview.fromJson(_data(payload)['review']);
    if (review.clientId != clientId || review.photoId != photoId) {
      throw const FormatException('Unexpected meal photo review.');
    }
    return review;
  }

  Future<MealPhoto> get(String clientId, String recordId, {String? viewerId}) =>
      _request(() async {
        final response = await _dio.get<Object?>(
          _photoPath(clientId, recordId),
          options: Options(extra: {ApiClient.expectedAccountUid: ?viewerId}),
        );
        final photo = MealPhoto.fromJson(_data(response.data)['record']);
        if (photo.id != recordId) {
          throw const FormatException('Unexpected meal photo record.');
        }
        return photo;
      }, action: 'load the meal photo details');

  Future<Uint8List> preview(
    String clientId,
    String recordId, {
    String? viewerId,
  }) => _request(() async {
    final response = await _dio.get<Uint8List>(
      '${_photoPath(clientId, recordId)}/photo',
      options: Options(
        responseType: ResponseType.bytes,
        extra: {ApiClient.expectedAccountUid: ?viewerId},
      ),
    );
    final bytes = response.data;
    final contentType = response.headers
        .value(Headers.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final format = bytes == null ? null : MealPhotoFormat.fromBytes(bytes);
    if (bytes == null || format == null || format.contentType != contentType) {
      throw const FormatException('Invalid meal photo preview.');
    }
    return bytes;
  }, action: 'open the meal photo');

  String _photoPath(String clientId, [String? recordId]) {
    final path = 'clients/${Uri.encodeComponent(clientId)}/records/meal-photos';
    return recordId == null ? path : '$path/${Uri.encodeComponent(recordId)}';
  }

  Map<String, dynamic> _data(Object? payload) {
    if (payload case {'data': final Map<String, dynamic> data}) return data;
    throw const FormatException('Missing meal photo response data.');
  }

  Future<T> _request<T>(
    Future<T> Function() request, {
    required String action,
  }) async {
    try {
      return await request();
    } on DioException catch (error) {
      throw _photoFailure(error, action);
    } on FormatException {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidResponse,
        'FitNep returned an unreadable meal photo response.',
      );
    }
  }
}

MealPhotoFailure _photoFailure(DioException error, String action) {
  final response = error.response;
  final cause = error.error;
  if (response == null && cause is DioException) {
    return _photoFailure(cause, action);
  }
  if (response?.statusCode == 401 || error.error is ApiAccountChanged) {
    return const MealPhotoFailure(
      MealPhotoFailureKind.sessionExpired,
      'Your session ended. Please sign in again.',
    );
  }
  final payload = response?.data;
  final code = payload is Map ? payload['code'] : null;
  final detail = payload is Map && payload['error'] is String
      ? payload['error'] as String
      : null;
  final transportFailure = connectionFailureKind(error);
  return switch (response?.statusCode) {
    400 => MealPhotoFailure(
      MealPhotoFailureKind.invalidRequest,
      detail ?? 'Check the scheduled meal and photo before trying again.',
    ),
    403 when code == 'meal-photo-sharing-required' =>
      MealPhotoFailure.sharingRequired,
    403 => const MealPhotoFailure(
      MealPhotoFailureKind.accessDenied,
      'You do not have permission to access this meal photo.',
    ),
    404 => MealPhotoFailure(
      MealPhotoFailureKind.notFound,
      detail ?? 'This meal photo is unavailable.',
    ),
    409 => MealPhotoFailure(
      MealPhotoFailureKind.conflict,
      detail ?? 'This upload conflicts with a previous upload or plan change.',
    ),
    413 => const MealPhotoFailure(
      MealPhotoFailureKind.invalidPhoto,
      mealPhotoFileMessage,
    ),
    408 || 429 => const MealPhotoFailure(
      MealPhotoFailureKind.unavailable,
      'FitNep could not complete the request. Please try again in a moment.',
    ),
    _ when transportFailure == ConnectionFailureKind.serverUnavailable =>
      MealPhotoFailure(
        MealPhotoFailureKind.unavailable,
        connectionFailureMessage(error, action: action),
      ),
    _
        when transportFailure == ConnectionFailureKind.offline ||
            transportFailure == ConnectionFailureKind.timeout =>
      MealPhotoFailure(
        MealPhotoFailureKind.connection,
        connectionFailureMessage(error, action: action),
      ),
    _ => MealPhotoFailure(
      MealPhotoFailureKind.invalidResponse,
      connectionFailureMessage(error, action: action),
    ),
  };
}
