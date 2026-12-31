import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fitnep/packages/models/payment_models.dart';
import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/shared/data/api_client.dart';
import 'package:fitnep/shared/data/token_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<RequestOptions> requests;
  late Map<String, Object?> answer;
  late int status;
  late PackageRepository repository;

  setUp(() {
    requests = [];
    status = 200;
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          final response = Response<Map<String, dynamic>>(
            requestOptions: options,
            statusCode: status,
            data: answer,
          );
          if (status < 400) return handler.resolve(response);
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: options,
              response: response,
            ),
          );
        },
      ),
    );
    repository = PackageRepository(
      ApiClient(tokenStorage: const TokenStorage(), dio: dio),
    );
  });

  // The client ID, reference and revision stop a proof or decision from
  // reaching the wrong or a changed payment. The request ID stops a repeat from
  // counting twice.
  test('Given each payment action, when it is sent, then the server gets '
      'exactly what protects it from a wrong or repeated payment', () async {
    answer = {
      'data': {'payment': _payment},
    };
    final payment = PackagePayment.fromJson(_payment);

    await repository.submitProof(
      membershipId: 'member/1',
      clientId: 'asha',
      reference: 'FN-1',
      requestId: 'request-1',
      bytes: Uint8List.fromList([1, 2, 3]),
      contentType: 'image/png',
    );
    await repository.reviewPayment(payment);
    await repository.reviewPayment(payment, reason: 'Unreadable photo');
    await repository.addAdjustment(
      paymentId: 'payment-1',
      reason: 'Refund',
      amountDeltaNpr: -500,
      requestId: 'request-2',
    );

    expect(requests.map((request) => request.method), everyElement('POST'));
    expect(requests.map((request) => [request.path, request.data]), [
      [
        '/payments/member%2F1/proof',
        {
          'proof_base64': 'AQID',
          'content_type': 'image/png',
          'request_id': 'request-1',
          'expected_client_id': 'asha',
          'expected_reference': 'FN-1',
        },
      ],
      [
        '/admin/payments/payment-1/verify',
        {'revision': 2, 'proof_reviewed': true},
      ],
      [
        '/admin/payments/payment-1/reject',
        {'revision': 2, 'reason': 'Unreadable photo'},
      ],
      [
        '/admin/payments/payment-1/adjustments',
        {
          'reason': 'Refund',
          'amount_delta_npr': -500,
          'request_id': 'request-2',
        },
      ],
    ]);
  });
}

const _package = {
  'id': 'premium',
  'name': 'Premium',
  'duration_days': 90,
  'price_npr': 5000,
  'features': ['Diet plan'],
};

const _payment = <String, dynamic>{
  'id': 'payment-1',
  'membership_id': 'member-1',
  'client_name': 'Asha Sharma',
  'package': _package,
  'amount_npr': 5000,
  'reference': 'FN-1',
  'qr_payload': 'fitnep-qr',
  'status': 'pending',
  'created_at': '2026-12-01T04:00:00.000Z',
  'revision': 2,
};
