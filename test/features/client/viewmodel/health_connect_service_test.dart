import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_health_connect.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const service = HealthConnectService();
  final now = DateTime.utc(2026, 12, 29, 10);
  final start = now.subtract(const Duration(hours: 6));

  for (final (name, permission, meters, kcal) in [
    ('distance in meters', 'distance', 3250.5, null),
    ('active calories in kcal', 'calories', null, 210.0),
  ]) {
    group('HealthConnectService.readDays: $name', () {
      late FakeHealthConnect phone;
      setUp(
        () => phone = FakeHealthConnect()
          ..now = now
          ..steps[0] = 100
          ..distance[0] = 3250.5
          ..calories[0] = 210.0,
      );

      test(
        'Given a total, when the days are read, then it is returned',
        () async {
          phone.granted = {permission};

          final day = (await service.readDays(start)).days.single;

          expect((day.distanceMeters, day.activeCaloriesKcal), (meters, kcal));
        },
      );

      test(
        'Given no permission, when the days are read, then it is null',
        () async {
          phone.granted = {'steps'};

          final day = (await service.readDays(start)).days.single;

          expect(day.steps, 100);
          expect((day.distanceMeters, day.activeCaloriesKcal), (null, null));
        },
      );

      test('Given PlatformException, when the days are read, then nothing is '
          'made up', () async {
        phone
          ..granted = {permission}
          ..readFailure = PlatformException(code: 'permission');

        await expectLater(
          service.readDays(start),
          throwsA(isA<PlatformException>()),
        );
      });
    });
  }

  for (final (granted, status) in [
    ({'steps', 'activity'}, HealthConnectStatus.granted),
    (
      {'steps', 'activity', 'distance', 'calories'},
      HealthConnectStatus.granted,
    ),
    ({'distance', 'calories'}, HealthConnectStatus.partiallyGranted),
    ({'steps', 'distance'}, HealthConnectStatus.partiallyGranted),
  ]) {
    test('Given $granted allowed, then the status is ${status.name}', () async {
      FakeHealthConnect().granted = granted;
      expect((await service.getAccess()).status, status);
    });
  }

  test(
    'Health Connect reports unavailable when the native plugin is absent',
    () async {
      expect(
        (await service.getAccess()).status,
        HealthConnectStatus.unavailable,
      );
      expect(
        (await service.requestPermissions()).status,
        HealthConnectStatus.unavailable,
      );
      expect(await service.openSettings(), isFalse);
      expect(await service.install(), isFalse);
    },
  );
}
