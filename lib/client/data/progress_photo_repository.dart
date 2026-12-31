import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/client_photo.dart';
import '../models/progress_photo.dart';
import '../../shared/data/api_client.dart';
import '../../shared/data/api_client_provider.dart';
import '../../shared/data/connection_failure.dart';

final progressPhotoRepositoryProvider = Provider<ProgressPhotoRepository>(
  (ref) => ProgressPhotoRepository(ref.watch(apiClientProvider).dio),
);

class ProgressPhotoRepository {
  ProgressPhotoRepository(this._dio);

  final Dio _dio;

  String _path(String clientId, [String? photoId]) {
    final path =
        'clients/${Uri.encodeComponent(clientId)}/records/progress-photos';
    return photoId == null ? path : '$path/${Uri.encodeComponent(photoId)}';
  }

  Future<List<ProgressPhoto>> history(String clientId, String viewerId) async {
    final photos = <ProgressPhoto>[];
    final cursors = <String>{};
    String? after;
    do {
      final response = await _read(
        _path(clientId),
        viewerId,
        query: {'after': ?after},
      );
      if (response.data
          case {
            'data': {
              'records': final List records,
              'next_cursor': final String? next,
            },
          }
          when next == null || (next.isNotEmpty && cursors.add(next))) {
        try {
          photos.addAll(records.map(ProgressPhoto.fromJson));
        } on FormatException {
          throw const ProgressPhotoReadFailure(
            'FitNep returned unreadable progress photo history.',
          );
        }
        after = next;
      } else {
        throw const ProgressPhotoReadFailure(
          'FitNep returned unreadable progress photo history.',
        );
      }
    } while (after != null);
    photos.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    return photos;
  }

  Future<Uint8List> preview(
    String clientId,
    String viewerId,
    String photoId,
  ) async {
    final response = await _read(
      '${_path(clientId, photoId)}/photo',
      viewerId,
      responseType: ResponseType.bytes,
    );
    final bytes = response.data;
    final contentType = response.headers
        .value(Headers.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (bytes is Uint8List &&
        contentType != null &&
        ClientPhotoFormat.fromBytes(bytes)?.contentType == contentType) {
      return bytes;
    }
    throw const ProgressPhotoReadFailure(
      'FitNep returned an unreadable photo.',
    );
  }

  Future<void> checkAccess(
    String clientId,
    String viewerId,
    String photoId,
  ) async {
    await _read(_path(clientId, photoId), viewerId);
  }

  Future<Response<Object?>> _read(
    String path,
    String viewerId, {
    Map<String, dynamic>? query,
    ResponseType responseType = ResponseType.json,
  }) async {
    try {
      return await _dio.get<Object?>(
        path,
        queryParameters: query,
        options: Options(
          responseType: responseType,
          extra: {ApiClient.expectedAccountUid: viewerId},
        ),
      );
    } on DioException catch (error) {
      final failure = error.error is DioException
          ? error.error as DioException
          : error;
      final message = switch (failure.response?.statusCode) {
        401 => 'Your session ended. Please sign in again.',
        403 => 'Progress photos can be viewed by the assigned dietitian while the client shares them.',
        404 => 'This progress photo is no longer available.',
        _ when failure.error is ApiAccountChanged =>
          'Your session ended. Please sign in again.',
        _ => connectionFailureMessage(failure, action: 'load progress photos'),
      };
      throw ProgressPhotoReadFailure(message);
    }
  }

  Future<void> upload(
    String clientId,
    ClientPhoto photo, {
    required String uploadId,
  }) async {
    if (ClientPhotoFormat.fromBytes(photo.bytes) != photo.format) {
      throw const ProgressPhotoUploadFailure(clientPhotoFileMessage);
    }
    try {
      final response = await _dio.post<Object?>(
        _path(clientId),
        data: photo.bytes,
        options: Options(
          contentType: photo.format.contentType,
          headers: {'X-FitNep-Upload-Id': uploadId},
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
      if (status == 409) {
        throw const ProgressPhotoUploadFailure(
          'Choose the photo again to start a new upload.',
        );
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

class ProgressPhotoReadFailure implements Exception {
  const ProgressPhotoReadFailure(this.message);

  final String message;
}
