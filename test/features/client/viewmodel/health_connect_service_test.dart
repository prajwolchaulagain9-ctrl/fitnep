import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
