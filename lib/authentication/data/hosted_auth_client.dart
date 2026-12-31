import 'package:cloud_functions/cloud_functions.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/api_client_provider.dart';
import '../../shared/data/connection_failure.dart';

typedef HostedAuthRequest = Future<Map<String, dynamic>> Function(
  String path,
  Map<String, Object> data,
);

final hostedAuthRequestProvider = Provider<HostedAuthRequest>((ref) {
  final dio = ref.watch(apiClientProvider).dio;
  return (path, data) async {
    try {
      final response = await dio.post<Map<String, dynamic>>(path, data: data);
      return Map<String, dynamic>.from(response.data?['data'] as Map? ?? {});
    } on DioException catch (error) {
      final body = error.response?.data;
      throw FirebaseFunctionsException(
        code: body is Map && body['code'] is String
            ? body['code'] as String
            : switch (error.response?.statusCode) {
                401 => 'unauthenticated',
                403 => 'permission-denied',
                404 => 'unimplemented',
                _
                    when connectionFailureKind(error) !=
                        ConnectionFailureKind.rejected =>
                  'unavailable',
                _ => 'failed-precondition',
              },
        message: 'The account service could not complete the request.',
        details: body is Map ? body['details'] : null,
      );
    }
  };
});
