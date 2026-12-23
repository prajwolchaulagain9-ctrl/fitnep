import 'package:dio/dio.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
import 'package:fitnep/repo/packages/package_purchase_remote_datasource.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    "Given a package purchase, when it is created, then only package and idempotency IDs are sent",
    () async {
      late RequestOptions capturedRequest;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            capturedRequest = options;
            handler.resolve(
              Response<Object?>(
                requestOptions: options,
                statusCode: 201,
                data: {
                  'data': {'purchase': _purchaseJson},
                },
              ),
            );
          },
        ),
      );
      final datasource = PackagePurchaseRemoteDatasourceImpl(
        ApiClient(tokenStorage: const TokenStorage(), dio: dio),
      );

      final purchase = await datasource.purchasePackage(
        packageId: 'premium',
        requestId: 'purchase-request-1',
      );

      expect(capturedRequest.method, 'POST');
      expect(
        capturedRequest.uri.toString(),
        'https://api.fitnep.test/purchases',
      );
      expect(capturedRequest.data, {
        'package_id': 'premium',
        'request_id': 'purchase-request-1',
      });
      expect(purchase.pricePaid, 5000);
    },
  );

  test("Given a purchase snapshot endpoint, when membership terms load, then they load from the endpoint", () async {
    late RequestOptions capturedRequest;
    final dio = Dio(BaseOptions(baseUrl: 'https://api.fitnep.test/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedRequest = options;
          handler.resolve(
            Response<Object?>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': {'purchase': _purchaseJson},
              },
            ),
          );
        },
      ),
    );
    final datasource = PackagePurchaseRemoteDatasourceImpl(
      ApiClient(tokenStorage: const TokenStorage(), dio: dio),
    );

    final purchase = await datasource.getCurrentPurchase();

    expect(capturedRequest.method, 'GET');
    expect(
      capturedRequest.uri.toString(),
      'https://api.fitnep.test/purchases/current',
    );
    expect(purchase?.featureDescription, _purchaseJson['feature_description']);
  });
}

const _purchaseJson = {
  'id': 'purchase-1',
  'package_id': 'premium',
  'package_name': 'Premium',
  'price_paid': 5000,
  'duration_months': 3,
  'feature_description': 'Diet Plan, Workout Plan, Weekly Consultation',
  'purchased_at': '2026-01-31T12:00:00.000Z',
  'expires_at': '2026-04-30T12:00:00.000Z',
};
