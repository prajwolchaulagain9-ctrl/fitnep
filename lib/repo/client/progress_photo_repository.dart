import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_photo.dart';
import '../shared/api_client.dart';
import '../shared/api_client_provider.dart';
import '../shared/connection_failure.dart';

final progressPhotoRepositoryProvider = Provider<ProgressPhotoRepository>(
  (ref) => ProgressPhotoRepository(ref.watch(apiClientProvider).dio),
);

class ProgressPhotoRepository {
  ProgressPhotoRepository(this._dio);

  final Dio _dio;

  Future<void> upload(String clientId, ClientPhoto photo) async {
    if (ClientPhotoFormat.fromBytes(photo.bytes) != photo.format) {
      throw const ProgressPhotoUploadFailure(clientPhotoFileMessage);
    }
    try {
      final response = await _dio.post<Object?>(
        'clients/${Uri.encodeComponent(clientId)}/records/progress-photos',
        data: photo.bytes,
        options: Options(
          contentType: photo.format.contentType,
          extra: {ApiClient.expectedAccountUid: clientId},
        ),
      );
      if (response.data case {'data': {'record': {'id': final String id}}}
          when id.isNotEmpty) {
        return;
      }
      throw const ProgressPhotoUploadFailure(
        'FitNep could not confirm the upload.',
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || error.error is ApiAccountChanged) {
        throw const ProgressPhotoUploadFailure(
          'Your session ended. Please sign in again.',
        );
      }
      if (status == 403) {
        throw const ProgressPhotoUploadFailure(
          'FitNep could not authorize this upload.',
          accessDenied: true,
        );
      }
      if (status == 400 || status == 413) {
        throw const ProgressPhotoUploadFailure(clientPhotoFileMessage);
      }
      throw ProgressPhotoUploadFailure(
        connectionFailureMessage(error, action: 'upload your progress photo'),
      );
    }
  }
}

class ProgressPhotoUploadFailure implements Exception {
  const ProgressPhotoUploadFailure(this.message, {this.accessDenied = false});

  final String message;
  final bool accessDenied;
}
