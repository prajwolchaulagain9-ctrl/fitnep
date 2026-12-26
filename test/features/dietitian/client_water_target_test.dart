import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/dietitian/widgets/client_water_target_section.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_water_server.dart' show FakeWaterServer;

void main() {
  Future<void> open(
    WidgetTester tester,
    _TargetApi api, {
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: const [ClientWaterTargetSection(clientId: 'client')],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String target) async {
    await tester.enterText(
      find.byKey(ClientWaterTargetSection.fieldKey),
      target,
    );
    await tester.tap(find.byKey(ClientWaterTargetSection.saveKey));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Given the default target, when the dietitian sets one, then it is checked, saved once and starts tomorrow',
    (tester) async {
      final api = _TargetApi();
      await open(tester, api);
      expect(find.text('2 L a day'), findsOneWidget);
      expect(find.textContaining('Default target.'), findsOneWidget);
      await tester.tap(find.byKey(ClientWaterTargetSection.editKey));
      await tester.pumpAndSettle();
      for (final bad in ['', '499', '6001']) {
        await save(tester, bad);
        expect(
          find.text('Enter a target between 500 and 6,000 ml.'),
          findsOneWidget,
        );
      }
      expect(api.saves, isEmpty);
      await save(tester, '2600');
      expect(api.saves, [
        {'target_ml': 2600, 'revision': 0},
      ]);
      expect(find.text('2 L a day'), findsOneWidget);
      expect(find.text('From tomorrow: 2.6 L'), findsOneWidget);
      expect(
        find.text('Water target saved. It starts tomorrow.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Given a target changed elsewhere, when the dietitian saves, then nothing is overwritten and the new one shows',
    (tester) async {
      final api = _TargetApi();
      await open(tester, api);
      await tester.tap(find.byKey(ClientWaterTargetSection.editKey));
      await tester.pumpAndSettle();
      api
        ..revision = 1
        ..next = 3000;
      await save(tester, '2600');
      expect(find.textContaining('changed in the meantime'), findsOneWidget);
      Navigator.of(tester.element(find.byKey(ClientWaterTargetSection.saveKey)))
          .pop();
      await tester.pumpAndSettle();
      expect(find.text('From tomorrow: 3 L'), findsOneWidget);
    },
  );

  testWidgets(
    'Given nutrition sharing is off, when the section loads, then it says why and offers no change',
    (tester) async {
      final api = _TargetApi()
        ..error = FakeWaterServer.failure(
          403,
          'nutrition-sharing-required',
          'Ask the client to enable Share nutrition records.',
        );
      await open(tester, api);
      expect(find.textContaining('Share nutrition records'), findsOneWidget);
      expect(find.byKey(ClientWaterTargetSection.editKey), findsNothing);
      expect(find.text('Try again'), findsNothing);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Given a 320 px phone with 2x text in $mode, when the target form opens, then it fits',
      (tester) async {
        await open(tester, _TargetApi(), mode: mode, textScale: 2);
        await tester.tap(find.byKey(ClientWaterTargetSection.editKey));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      },
    );
  }
}

class _TargetApi extends Fake implements AuthorizationRepository {
  int revision = 0;
  int? next;
  Object? error;
  final saves = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    expect(path, 'dietitian/assigned-clients/client/water-target');
    if (error case final error?) throw error;
    if (method == 'PUT') {
      if (data!['revision'] != revision) {
        throw FakeWaterServer.failure(409, 'target-changed');
      }
      saves.add(data);
      revision++;
      next = data['target_ml'] as int;
    }
    return {
      'today': FakeWaterServer.nepalDate(),
      'revision': revision,
      'current': {
        'target_ml': 2000,
        'source': 'default',
        'effective_from': null,
      },
      'next': next == null
          ? null
          : {'target_ml': next, 'effective_from': FakeWaterServer.nepalDate(1)},
    };
  }
}
