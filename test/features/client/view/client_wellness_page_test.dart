import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/client/client_dashboard_providers.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('age and first name helpers', () {
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 14)), 25);
    expect(ageFromBirthDate('2000-06-15', DateTime(2026, 6, 15)), 26);
    expect(ageFromBirthDate('', DateTime(2026)), isNull);
    expect(ageFromBirthDate('2030-01-01', DateTime(2026)), isNull);
    expect(firstNameOf('  Asha  Kumari Rai '), 'Asha');
    expect(firstNameOf(' '), isNull);
    const snapshot = ClientHealthSnapshot(heightCm: 160, weightKg: 64, age: 30);
    expect(snapshot.bmi!.bmi, 25);
    expect(snapshot.bmiFor(56)!.headline, 'Normal weight');
    expect(const ClientHealthSnapshot(weightKg: 60).bmi, isNull);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('wellness page shows BMI and history at 320px 2x ($mode)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _HistoryApi([
        _record('v2', 62.5, '2026-03-01T04:00:00Z'),
        _record('v1', 65, '2026-01-01T04:00:00Z'),
      ]);
      await tester.pumpWidget(_app(api, mode: mode, textScale: 2));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(api.paths, ['clients/wellness-client/weight-history']);
      expect(find.byKey(const Key('client_wellness_bmi_card')), findsOneWidget);
      // Latest weight 62.5 kg with the setup height of 160 cm.
      expect(find.text('24.4 kg/m²'), findsOneWidget);
      expect(find.text('Normal weight'), findsOneWidget);
      expect(find.text('62.5 kg'), findsNWidgets(2));
      expect(find.textContaining('since first record'), findsOneWidget);
      expect(find.textContaining('Update'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });
  }

  testWidgets('wellness page explains missing data without actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(_HistoryApi(const []), heightCm: null, weightKg: null),
    );
    await tester.pumpAndSettle();
    expect(find.text('BMI not available'), findsOneWidget);
    expect(find.textContaining('No weight history yet'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });
}

Widget _app(
  _HistoryApi api, {
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  num? heightCm = 160,
  num? weightKg = 64,
}) => ProviderScope(
  retry: (_, _) => null,
  overrides: [
    authorizationRepositoryProvider.overrideWithValue(api),
    clientOnboardingProgressProvider.overrideWith(
      (ref, uid) async => ClientOnboardingProgress(
        status: ClientOnboardingStatus.completed,
        heightCm: heightCm,
        weightKg: weightKg,
      ),
    ),
  ],
  child: MaterialApp(
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: mode,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: const ClientWellnessPage(clientId: 'wellness-client'),
  ),
);

Map<String, dynamic> _record(String id, num weight, String at) => {
  'id': id,
  'details': {'weight_kg': weight},
  'recorded_at': at,
};

class _HistoryApi extends Fake implements AuthorizationRepository {
  _HistoryApi(this.records);

  final List<Map<String, dynamic>> records;
  final paths = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    expect(method, 'GET');
    expect(path, 'profile/me');
    return {
      'account': {
        'id': 'wellness-client',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'full_name': 'Wellness Client',
        'date_of_birth': '1990-01-01',
      },
    };
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    expect(key, 'records');
    paths.add(path);
    return records;
  }
}
