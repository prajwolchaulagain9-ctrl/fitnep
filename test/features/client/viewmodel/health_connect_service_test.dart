import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fitnep/health_connect');

  HealthConnectService serviceWithHandler(
    Future<dynamic> Function(MethodCall) handler,
  ) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, handler);
    return HealthConnectService();
  }

  void resetHandler() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
  }

  group('HealthConnectService.readDistance', () {
    test(
      'Given native returns valid distance map, when readDistance is called, '
      'then it returns the parsed map with meters',
      () async {
        final service = serviceWithHandler((call) async {
          expect(call.method, 'readDistance');
          return <String, dynamic>{
            'totalDistanceMeters': 3250.5,
            'recordCount': 3,
            'source': 'HEALTH_CONNECT',
          };
        });

        final result = await service.readDistance();

        resetHandler();
        expect(result, isNotNull);
        expect(result!['totalDistanceMeters'], 3250.5);
        expect(result['recordCount'], 3);
        expect(result['source'], 'HEALTH_CONNECT');
      },
    );

    test('Given native returns null, when readDistance is called, '
        'then it returns null', () async {
      final service = serviceWithHandler((call) async {
        expect(call.method, 'readDistance');
        return null;
      });

      final result = await service.readDistance();

      resetHandler();
      expect(result, isNull);
    });

    test('Given PlatformException is thrown, when readDistance is called, '
        'then it returns null', () async {
      final service = serviceWithHandler((call) async {
        expect(call.method, 'readDistance');
        throw PlatformException(
          code: 'UNAVAILABLE',
          message: 'Health Connect not available',
        );
      });

      final result = await service.readDistance();

      resetHandler();
      expect(result, isNull);
    });
  });

  group('HealthConnectService.readCalories', () {
    test(
      'Given native returns valid calories map, when readCalories is called, '
      'then it returns the parsed map with kcal',
      () async {
        final service = serviceWithHandler((call) async {
          expect(call.method, 'readCalories');
          return <String, dynamic>{
            'totalActiveCaloriesKcal': 210.0,
            'recordCount': 2,
            'source': 'HEALTH_CONNECT',
          };
        });

        final result = await service.readCalories();

        resetHandler();
        expect(result, isNotNull);
        expect(result!['totalActiveCaloriesKcal'], 210.0);
        expect(result['recordCount'], 2);
        expect(result['source'], 'HEALTH_CONNECT');
      },
    );

    test('Given native returns null, when readCalories is called, '
        'then it returns null', () async {
      final service = serviceWithHandler((call) async {
        expect(call.method, 'readCalories');
        return null;
      });

      final result = await service.readCalories();

      resetHandler();
      expect(result, isNull);
    });

    test('Given PlatformException is thrown, when readCalories is called, '
        'then it returns null', () async {
      final service = serviceWithHandler((call) async {
        expect(call.method, 'readCalories');
        throw PlatformException(
          code: 'PERMISSION_DENIED',
          message: 'Permission not granted',
        );
      });

      final result = await service.readCalories();

      resetHandler();
      expect(result, isNull);
    });
  });

  test(
    'Health Connect reports unavailable when the native plugin is absent',
    () async {
      final service = HealthConnectService();
      expect(await service.isAvailable(), isFalse);
      expect(await service.getStatus(), HealthConnectStatus.unavailable);
      expect(
        await service.requestPermissions(),
        HealthConnectStatus.unavailable,
      );
      expect(await service.revokePermissions(), isFalse);
    },
  );
}
