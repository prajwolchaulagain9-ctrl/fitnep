import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/role_permissions.dart';
import 'package:fitnep/model/client/health_data_record.dart';
import 'package:fitnep/model/client/step_history.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/health_connection_store.dart';
import 'package:fitnep/repo/client/health_data_repository.dart';
import 'package:fitnep/view/client/pages/client_health_data_page.dart';
import 'package:fitnep/view/client/pages/client_health_permission_request_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/client/client_health_data.dart';
import 'package:fitnep/viewmodel/client/health_connect_repository.dart';
import 'package:fitnep/viewmodel/client/health_connect_service.dart';
import 'package:fitnep/viewmodel/client/health_data_sync_controller.dart';
import 'package:fitnep/viewmodel/client/step_upload.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/fake_health_connect.dart';
import '../../support/step_history_server.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'client';
}

class _Firestore extends Fake implements FirebaseFirestore {}

final _owner = NotifierProvider<_Owner, String?>(_Owner.new);

class _Owner extends Notifier<String?> {
  @override
  String? build() => 'client';
  void signIn(String? uid) => state = uid;
}

late FakeHealthConnect phone;
late StepHistoryServer server;

/// The Nepal date [days] ago.
String _ago(int days) =>
    stepHistoryDate(nepalToday(DateTime.now()).subtract(Duration(days: days)));

ProviderContainer _app({HealthDataRepository? health}) => ProviderContainer(
  retry: (_, _) => null,
  overrides: [
    healthDataOwnerProvider.overrideWith((ref) => ref.watch(_owner)),
    authorizationRepositoryProvider.overrideWithValue(
      AuthorizationRepository(server.client(), _Firestore()),
    ),
    if (health != null) healthDataRepositoryProvider.overrideWithValue(health),
  ],
);

/// An opened Home or Health Data page, without its widgets.
ProviderContainer _open({HealthDataRepository? health}) {
  final app = _app(health: health);
  addTearDown(app.dispose);
  app.listen(stepUploadProvider, (_, _) {}, fireImmediately: true);
  app.listen(healthDataTodayProvider, (_, _) {}, fireImmediately: true);
  return app;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<HealthConnectStatus> _connect(ProviderContainer app) async {
  final status = await app
      .read(clientHealthDataConnectedProvider.notifier)
      .connect();
  await _settle();
  return status;
}

Future<void> _readAgain(ProviderContainer app) async {
  app.invalidate(healthDataRecordsProvider);
  await _settle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    phone = FakeHealthConnect();
    server = StepHistoryServer()..today = _ago(0);
  });

  group('Permissions', () {
    for (final (name, granted, status) in [
      ('nothing', <String>{}, HealthConnectStatus.denied),
      ('steps only', {'steps'}, HealthConnectStatus.partiallyGranted),
      ('activity only', {'activity'}, HealthConnectStatus.partiallyGranted),
      (
        'only the extras',
        {'distance', 'calories'},
        HealthConnectStatus.partiallyGranted,
      ),
      (
        'steps and distance',
        {'steps', 'distance'},
        HealthConnectStatus.partiallyGranted,
      ),
      ('both', {'steps', 'activity'}, HealthConnectStatus.granted),
    ]) {
      test(
        'Given the client allows $name, when they connect, then the status says so',
        () async {
          phone.willGrant = granted;
          final app = _open();
          await _settle();
          expect(phone.count('requestPermissions'), 0);
          expect(await _connect(app), status);
          expect(app.read(clientHealthDataConnectedProvider), status);
          expect(
            app.read(healthPermissionsProvider).map((p) => p.name).toSet(),
            granted,
          );
          expect(phone.count('readDays'), granted.isEmpty ? 0 : 1);
        },
      );
    }

    test('Given a request is open, when the client asks again, then Android is asked once and the grant is kept', () async {
      final gate = phone.gate = Completer<void>();
      final app = _open();
      await _settle();
      final connection = app.read(clientHealthDataConnectedProvider.notifier);
      final answers = [connection.connect(), connection.connect()];
      await _settle();
      expect(phone.count('requestPermissions'), 1);
      gate.complete();
      expect(await Future.wait(answers), [
        HealthConnectStatus.granted,
        HealthConnectStatus.granted,
      ]);
      expect((await HealthConnectionStore().read('client'))!.connected, isTrue);
    });

    test('Given a partial connection, when a review fails, then the connection and its readings stay', () async {
      phone
        ..willGrant = {'steps'}
        ..steps[0] = 1200;
      final app = _open();
      await _connect(app);
      phone.failure = PlatformException(code: 'failed');
      expect(await _connect(app), HealthConnectStatus.error);
      phone.failure = null;
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.partiallyGranted,
      );
      expect(app.read(healthDataTodayProvider).requireValue.totalSteps, 1200);
    });

    test('Given a partial connection, when one permission replaces another, then the days are read again and nothing old is kept', () async {
      phone
        ..willGrant = {'steps'}
        ..steps[0] = 1200
        ..minutes[0] = 30;
      final app = _open();
      await _connect(app);
      phone.granted = {'activity'};
      await app
          .read(clientHealthDataConnectedProvider.notifier)
          .refreshStatus();
      await _settle();
      // The status is the same; what is allowed is not.
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.partiallyGranted,
      );
      final today = app.read(healthDataTodayProvider).requireValue;
      expect((today.totalSteps, today.totalActiveMinutes), (null, 30));
    });

    test('Given a refusal, when the client allows data in Android settings, then it no longer says denied, and connecting still needs their choice', () async {
      phone.willGrant = {};
      final app = _open();
      await _connect(app);
      final connection = app.read(clientHealthDataConnectedProvider.notifier);
      await connection.refreshStatus();
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.denied,
      );
      phone.granted = {'steps'};
      await connection.refreshStatus();
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.notRequested,
      );
      expect(phone.count('readDays'), 0);
    });

    test('Given a connected client whose status check fails, when it is checked again, then the connection is back', () async {
      phone.steps[0] = 1200;
      final app = _open();
      await _connect(app);
      final connection = app.read(clientHealthDataConnectedProvider.notifier);
      phone.failure = PlatformException(code: 'failed');
      await connection.refreshStatus();
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.error,
      );
      phone.failure = null;
      await connection.refreshStatus();
      await _settle();
      expect(app.read(healthDataTodayProvider).requireValue.totalSteps, 1200);
    });

    test('Given no usable Health Connect, when the status is read, then it says why and nothing is asked', () async {
      const service = HealthConnectService();
      phone.availability = 'install';
      expect(
        (await service.getAccess()).status,
        HealthConnectStatus.needsInstall,
      );
      phone.availability = 'unavailable';
      expect(
        (await service.requestPermissions()).status,
        HealthConnectStatus.unavailable,
      );
      phone
        ..availability = 'available'
        ..failure = PlatformException(code: 'failed');
      expect((await service.getAccess()).status, HealthConnectStatus.error);
      expect(phone.calls, isNot(contains('requestPermissions')));
      // An iPhone has no such channel.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(HealthConnectService.channel, null);
      expect(
        (await service.getAccess()).status,
        HealthConnectStatus.unavailable,
      );
      expect(await service.openSettings(), isFalse);
    });
  });

  group('Reading', () {
    HealthConnectHealthDataRepository repository(HealthConnectStatus status) =>
        HealthConnectHealthDataRepository(
          const HealthConnectService(),
          status,
          now: () => phone.now!,
        );

    test('Given readings around Nepal midnight, when days are read, then they start at 18:15 UTC and each total keeps its own Nepal date', () async {
      // 00:05 on December 30 in Nepal, still December 29 in UTC.
      phone
        ..now = DateTime.utc(2026, 12, 29, 18, 20)
        ..granted = {'steps', 'activity'}
        ..steps.addAll({0: 12, 1: 8150, 3: 0})
        ..minutes.addAll({1: 45, 2: 10});
      final result = await repository(HealthConnectStatus.granted)
          .getStepsAndActivity();
      // 30 days with today: December 1 to 30.
      expect(phone.readFrom, DateTime.utc(2026, 11, 30, 18, 15));
      expect(
        [
          for (final r in result.records)
            (stepHistoryDate(r.day!), r.steps, r.activeMinutes),
        ],
        [
          ('2026-12-30', 12, null),
          ('2026-12-29', 8150, 45),
          // No steps is missing, and a recorded zero stays zero.
          ('2026-12-28', null, 10),
          ('2026-12-27', 0, null),
        ],
      );
      for (final record in result.records) {
        expect(record.isMock, isFalse);
        expect(record.source, healthConnectSource);
        expect(record.recordedAt, phone.now);
      }
      final today = HealthDataToday.fromRecords(result.records, now: phone.now);
      expect((today.totalSteps, today.totalActiveMinutes), (12, null));
    });

    test('Given no connection or a failing read, when days are read, then there are no records and no made-up numbers', () async {
      phone.now = DateTime.utc(2026, 12, 29, 6);
      for (final status in HealthConnectStatus.values) {
        if (status.isConnected) continue;
        final result = await repository(status).getStepsAndActivity();
        expect((result.records.length, result.hasError), (0, true));
      }
      expect(phone.calls, isEmpty);
      phone.failure = PlatformException(code: 'permission');
      final result = await repository(HealthConnectStatus.granted)
          .getStepsAndActivity();
      expect((result.records.length, result.hasError), (0, true));
    });
  });

  group('Saving', () {
    test('Given a new connection, when days are read, then whole step totals are sent as the server expects, without activity minutes or missing days', () async {
      phone
        ..steps.addAll({0: 1200, 1: 8150, 4: 0})
        ..minutes.addAll({0: 30, 2: 20});
      final app = _open();
      await _connect(app);
      final body = server.uploads.single;
      expect(body.keys, {'installation_id', 'days'});
      expect(
        body['installation_id'],
        matches(RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{7,63}$')),
      );
      final days = (body['days'] as List).cast<Map<String, Object?>>();
      expect(
        {for (final day in days) day['date']: day['steps']},
        {_ago(0): 1200, _ago(1): 8150, _ago(4): 0},
      );
      for (final day in days) {
        expect(day.keys, {'date', 'steps', 'observed_at'});
        expect(day['observed_at'], endsWith('Z'));
      }
      expect(app.read(stepUploadProvider), isA<StepUploadSaved>());
    });

    test('Given saved days, when they are read again, then only a changed total is sent, as a whole total of the same installation', () async {
      phone.steps.addAll({0: 1200, 1: 8150});
      final app = _open();
      await _connect(app);
      await _readAgain(app);
      expect(server.uploads, hasLength(1));
      // A late watch sync corrects yesterday, also downwards.
      phone.steps.addAll({0: 1500, 1: 8000});
      await _readAgain(app);
      expect(server.uploads, hasLength(2));
      expect(server.steps, {_ago(0): 1500, _ago(1): 8000});
      expect(
        server.uploads.map((body) => body['installation_id']).toSet(),
        hasLength(1),
      );
    });

    test('Given the app starts again on the same day, when it reads, then only today is sent; on a new day every day is', () async {
      phone.steps.addAll({0: 1200, 1: 8150});
      final first = _app();
      first.listen(stepUploadProvider, (_, _) {}, fireImmediately: true);
      await _connect(first);
      first.dispose();

      phone.steps[0] = 1300;
      _open();
      await _settle();
      expect(server.uploads, hasLength(2));
      expect(server.uploads.last['days'], hasLength(1));

      await HealthConnectionStore().setSentAllOn('client', _ago(1));
      _open();
      await _settle();
      expect(server.uploads.last['days'], hasLength(2));
    });

    for (final (name, status, code) in [
      ('a busy server', 503, 'activity-busy'),
      ('a refusal', 403, 'permission-denied'),
    ]) {
      test(
        'Given $name, when days are sent, then it is reported once and the next reading sends them all again',
        () async {
          phone.steps.addAll({0: 1200, 1: 8150});
          server.refusals.add((status, code));
          final app = _open();
          await _connect(app);
          expect(app.read(stepUploadProvider), isA<StepUploadFailed>());
          expect(server.uploads, hasLength(1));
          await _readAgain(app);
          expect(app.read(stepUploadProvider), isA<StepUploadSaved>());
          expect(server.uploads.last['days'], hasLength(2));
        },
      );
    }

    test(
      'Given mock data, when it is read, then it is shown but never sent',
      () async {
        final app = _open(health: const MockHealthDataRepository());
        await _connect(app);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _settle();
        final today = app.read(healthDataTodayProvider).requireValue;
        expect(server.requests, isEmpty);
        expect(
          (await app.read(healthDataRecordsProvider.future)).records
              .every((record) => record.isMock),
          isTrue,
        );
        expect(today, isNotNull);
      },
    );

    test('Given only activity is allowed, when days are read, then nothing is sent', () async {
      phone
        ..willGrant = {'activity'}
        ..steps[0] = 1200
        ..minutes[0] = 30;
      final app = _open();
      await _connect(app);
      final today = app.read(healthDataTodayProvider).requireValue;
      expect((today.totalSteps, today.totalActiveMinutes), (null, 30));
      expect(server.requests, isEmpty);
    });

    test('Given only steps are allowed, when days are read, then steps are sent and nothing else is read', () async {
      phone
        ..willGrant = {'steps'}
        ..steps[0] = 1200
        ..minutes[0] = 30
        ..distance[0] = 900
        ..calories[0] = 40;
      final app = _open();
      await _connect(app);
      final today = app.read(healthDataTodayProvider).requireValue;
      expect(
        (
          today.totalSteps,
          today.totalActiveMinutes,
          today.totalDistanceMeters,
          today.totalActiveCaloriesKcal,
        ),
        (1200, null, null, null),
      );
      expect(server.steps, {_ago(0): 1200});
    });

    test('Given only distance and calories, when days are read, then they are shown and nothing is sent', () async {
      phone
        ..willGrant = {'distance', 'calories'}
        ..steps[0] = 1200
        ..distance[0] = 900
        ..calories[0] = 40;
      final app = _open();
      await _connect(app);
      final today = app.read(healthDataTodayProvider).requireValue;
      expect(
        (
          today.totalSteps,
          today.totalDistanceMeters,
          today.totalActiveCaloriesKcal,
        ),
        (null, 900.0, 40.0),
      );
      expect(server.requests, isEmpty);
    });

    test('Given impossible totals beside a real one, when days are read, then only the real one is sent', () async {
      phone.steps.addAll({0: 1200, 1: -5, 2: maxDailySteps + 1});
      final app = _open();
      await _connect(app);
      expect(server.steps, {_ago(0): 1200});
      expect(server.uploads.single['days'], hasLength(1));
    });

    test('Given steps are allowed in a later review, when it ends, then every readable day is sent', () async {
      phone
        ..willGrant = {'activity'}
        ..steps.addAll({0: 1200, 1: 8150});
      final app = _open();
      await _connect(app);
      expect(server.requests, isEmpty);
      phone.willGrant = {'steps'};
      expect(await _connect(app), HealthConnectStatus.granted);
      expect(server.steps, {_ago(0): 1200, _ago(1): 8150});
    });

    test('Given the client deleted the history, when days are read, then they are offered again for the server to decide', () async {
      phone.steps.addAll({0: 1200, 1: 8150});
      final app = _open();
      await _connect(app);
      await app.read(healthConnectionStoreProvider).forgetSent('client');
      await _readAgain(app);
      expect(server.uploads.last['days'], hasLength(2));
    });
  });

  group('Disconnecting', () {
    test('Given a connected client, when they disconnect, then reading and sending stop, also after a restart, and nothing is deleted', () async {
      phone.steps[0] = 1200;
      final app = _open();
      await _connect(app);
      final (reads, requests) = (phone.count('readDays'), server.log.length);
      await app.read(clientHealthDataConnectedProvider.notifier).disconnect();
      phone.steps[0] = 2000;
      await _readAgain(app);
      // Android still allows it.
      expect(phone.granted, isNotEmpty);
      final restarted = _open();
      await _settle();
      expect(
        restarted.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.notRequested,
      );
      expect(phone.count('readDays'), reads);
      expect(server.log, hasLength(requests));
      expect(server.log, isNot(contains(startsWith('DELETE'))));
      expect(server.steps, {_ago(0): 1200});

      // Connecting again is the same installation.
      await _connect(restarted);
      expect(
        server.uploads.map((body) => body['installation_id']).toSet(),
        hasLength(1),
      );
      expect(server.steps, {_ago(0): 2000});
    });

    test('Given a reading is running, when the client disconnects, then it is never sent', () async {
      phone
        ..steps[0] = 1200
        ..granted = {'steps', 'activity'};
      await HealthConnectionStore().setConnected('client', connected: true);
      final gate = phone.gate = Completer<void>();
      final app = _open();
      await _settle();
      expect(phone.count('readDays'), 1);
      await app.read(clientHealthDataConnectedProvider.notifier).disconnect();
      gate.complete();
      await _settle();
      expect(server.requests, isEmpty);
      expect(app.read(healthDataPausedProvider), isTrue);
    });

    test('Given the permission is removed in Android, when the status is checked, then reading stops', () async {
      phone.steps[0] = 1200;
      final app = _open();
      await _connect(app);
      phone.granted = {};
      await app
          .read(clientHealthDataConnectedProvider.notifier)
          .refreshStatus();
      final reads = phone.count('readDays');
      await _readAgain(app);
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.notRequested,
      );
      expect(phone.count('readDays'), reads);
    });
  });

  group('Accounts', () {
    for (final (role, active, owner) in [
      (FitNepRole.client, true, 'client'),
      (FitNepRole.client, false, null),
      (FitNepRole.staff, true, null),
      (FitNepRole.dietitian, true, null),
      (FitNepRole.admin, true, null),
    ]) {
      test(
        'Given ${active ? 'an active' : 'an inactive'} ${role.name}, when the owner of phone data is asked, then it is ${owner ?? 'nobody'}',
        () async {
          final app = ProviderContainer(
            overrides: [
              authenticationStateProvider.overrideWithValue(AsyncData(_User())),
              accountSessionProvider.overrideWithValue(
                AsyncData(
                  FitNepAccount(
                    id: 'client',
                    fullName: 'Test',
                    email: 'test@fitnep.test',
                    role: role,
                    isActive: active,
                    createdAt: DateTime.utc(2026),
                    updatedAt: DateTime.utc(2026),
                  ),
                ),
              ),
            ],
          );
          addTearDown(app.dispose);
          expect(app.read(healthDataOwnerProvider), owner);
        },
      );
    }

    test('Given another client or a staff member signs in on the same phone, when the app reads, then nothing is read or sent for them', () async {
      phone.steps[0] = 1200;
      final app = _open();
      await _connect(app);
      final (reads, requests) = (phone.count('readDays'), server.log.length);
      for (final uid in ['other', null]) {
        app.read(_owner.notifier).signIn(uid);
        await _settle();
        await _readAgain(app);
        expect(
          app.read(clientHealthDataConnectedProvider),
          HealthConnectStatus.notRequested,
        );
      }
      expect(phone.count('readDays'), reads);
      expect(server.log, hasLength(requests));
      app.read(_owner.notifier).signIn('client');
      await _settle();
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.granted,
      );
    });

    test('Given one client disconnected, when another connected client signs in, then only the first one stays without readings', () async {
      phone
        ..steps[0] = 1200
        ..granted = {'steps', 'activity'};
      final store = HealthConnectionStore();
      await store.setConnected('client', connected: true);
      await store.setConnected('other', connected: true);
      final app = _open();
      await _settle();
      await app.read(clientHealthDataConnectedProvider.notifier).disconnect();

      app.read(_owner.notifier).signIn('other');
      await _settle();
      expect(app.read(healthDataPausedProvider), isFalse);
      expect(app.read(healthDataTodayProvider).requireValue.totalSteps, 1200);

      app.read(_owner.notifier).signIn('client');
      await _settle();
      expect(app.read(healthDataPausedProvider), isTrue);
      expect(
        app.read(clientHealthDataConnectedProvider),
        HealthConnectStatus.notRequested,
      );
      expect(app.read(healthPermissionsProvider), isEmpty);
    });

    test('Given two accounts connect on one phone, when their installation IDs are compared, then they differ', () async {
      final store = HealthConnectionStore();
      await store.setConnected('a', connected: true);
      await store.setConnected('b', connected: true);
      expect(
        (await store.read('a'))!.installationId,
        isNot((await store.read('b'))!.installationId),
      );
    });
  });

  group('Health Data page', () {
    Future<ProviderContainer> open(
      WidgetTester tester, {
      ThemeMode mode = ThemeMode.light,
      double textScale = 1,
      Widget page = const ClientHealthDataPage(clientId: 'client'),
      bool settle = true,
    }) async {
      tester.view.physicalSize = Size(320, textScale == 1 ? 3600 : 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = _app();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: page,
          ),
        ),
      );
      if (settle) {
        await tester.pumpAndSettle();
      } else {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }
      return app;
    }

    Future<void> connected() async {
      phone.granted = {'steps', 'activity'};
      await HealthConnectionStore().setConnected('client', connected: true);
    }

    testWidgets(
      'Given a connected phone, when the page opens, then real totals show, and disconnecting asks first and removes them',
      (tester) async {
        await connected();
        phone
          ..steps.addAll({0: 1200, 1: 8150})
          ..minutes[1] = 45;
        await open(tester);
        expect(find.text('1200'), findsOneWidget);
        expect(find.text('Nothing recorded yet today'), findsOneWidget);
        expect(find.text('8150 steps · 45 min'), findsOneWidget);
        expect(find.textContaining('isMock'), findsNothing);
        expect(find.text('MOCK DATA'), findsNothing);
        await tester.tap(find.byKey(const Key('client_health_data_settings')));
        expect(phone.count('openSettings'), 1);

        await tester.tap(
          find.byKey(const Key('client_health_data_disconnect')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('will not be deleted'), findsOneWidget);
        expect(find.text('1200'), findsOneWidget);
        await tester.tap(find.text('Disconnect'));
        await tester.pumpAndSettle();
        expect(find.text('Not Connected'), findsOneWidget);
        expect(find.text('1200'), findsNothing);
        expect(server.log, isNot(contains(startsWith('DELETE'))));
      },
    );

    /// Everything the card with [title] says.
    List<String> cardWith(WidgetTester tester, String title) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find
              .ancestor(
                of: find.text(title).last,
                matching: find.byType(FitCard),
              )
              .first,
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ];

    for (final (name, steps, value, caption) in [
      ('a recorded zero', 0, '0', '· HEALTH CONNECT'),
      ('no steps', null, '—', 'Nothing recorded yet today'),
    ]) {
      testWidgets(
        'Given a connected phone with $name today, when the page opens, then steps and goal keep zero and missing apart',
        (tester) async {
          await connected();
          server.goalSteps = 8000;
          phone.steps[1] = 4321;
          if (steps != null) phone.steps[0] = steps;
          await open(tester);
          final card = cardWith(tester, 'Steps today');
          expect(card, contains(value));
          expect(card.last, endsWith(caption));
          expect(
            find.text('0%'),
            steps == null ? findsNothing : findsOneWidget,
          );
          expect(
            find.textContaining('No step data yet'),
            steps == null ? findsOneWidget : findsNothing,
          );
        },
      );
    }

    testWidgets(
      'Given a slow reading that then fails, when the page shows, then it says Loading and then that it failed, never that nothing was recorded',
      (tester) async {
        await connected();
        server.goalSteps = 8000;
        final gate = phone.gate = Completer<void>();
        await open(tester, settle: false);
        expect(cardWith(tester, 'Steps today').last, 'Loading');
        expect(find.text('Loading your steps…'), findsOneWidget);
        gate.completeError(PlatformException(code: 'failed'));
        await tester.pumpAndSettle();
        for (final title in ['Steps today', 'Activity minutes']) {
          expect(cardWith(tester, title).last, 'Could not load');
        }
        expect(find.textContaining('did not answer'), findsWidgets);
        expect(
          find.textContaining('Your steps could not be loaded'),
          findsOneWidget,
        );
        expect(find.textContaining('recorded yet today'), findsNothing);
        expect(find.textContaining('No step data yet'), findsNothing);
      },
    );

    for (final disconnect in [true, false]) {
      testWidgets(
        'Given steps and progress, when the client ${disconnect ? 'disconnects' : 'removes the permission'}, then no frame shows them without a connection',
        (tester) async {
          await connected();
          server.goalSteps = 8000;
          phone.steps.addAll({0: 6000, 1: 4321});
          final app = await open(tester);
          expect(find.text('75%'), findsOneWidget);
          final connection = app.read(
            clientHealthDataConnectedProvider.notifier,
          );
          if (disconnect) {
            unawaited(connection.disconnect());
          } else {
            phone.granted = {};
            unawaited(connection.refreshStatus());
          }
          for (var frame = 0; frame < 20; frame++) {
            final known = app.read(clientHealthDataConnectedProvider);
            await tester.pump();
            if (known.isConnected) continue;
            for (final old in ['6000', '75%', '4321 steps']) {
              expect(find.text(old), findsNothing, reason: 'frame $frame');
            }
          }
          await tester.pumpAndSettle();
          expect(cardWith(tester, 'Steps today').last, 'Not connected');
          expect(find.textContaining('No step data yet'), findsOneWidget);
        },
      );
    }

    testWidgets(
      'Given only the step permission is removed, when it is checked, then the old steps go at once and the page points to the permission',
      (tester) async {
        await connected();
        server.goalSteps = 8000;
        phone
          ..steps[0] = 6000
          ..minutes[0] = 30;
        final app = await open(tester);
        phone
          ..granted = {'activity'}
          ..gate = Completer<void>();
        await app
            .read(clientHealthDataConnectedProvider.notifier)
            .refreshStatus();
        await tester.pump();
        expect(find.text('6000'), findsNothing);
        expect(find.text('75%'), findsNothing);
        phone.gate!.complete();
        await tester.pumpAndSettle();
        expect(
          cardWith(tester, 'Steps today').last,
          'Steps are not allowed in Health Connect.',
        );
        expect(cardWith(tester, 'Activity minutes'), contains('30'));
      },
    );

    testWidgets(
      'Given the page is open, when the client returns to the app, then new steps show without an error',
      (tester) async {
        await connected();
        phone.steps[0] = 1200;
        final app = await open(tester);
        Future<void> leaveAndReturn() async {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        phone.steps[0] = 1500;
        // Old listeners would add readings with every return.
        for (var reads = 2; reads <= 6; reads++) {
          await leaveAndReturn();
          expect(phone.count('readDays'), reads);
        }
        expect(find.text('1500'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        app.dispose();
        await leaveAndReturn();
        expect(phone.count('readDays'), 6);
      },
    );

    testWidgets(
      'Given saving fails, when the page shows, then it says so and Try again saves',
      (tester) async {
        await connected();
        phone.steps[0] = 1200;
        // The first request is the step goal or the upload; refuse both.
        server.refusals.addAll([
          (503, 'activity-busy'),
          (503, 'activity-busy'),
        ]);
        await open(tester);
        final failure = find.widgetWithText(Column, 'Steps not saved yet');
        expect(failure, findsWidgets);
        await tester.tap(
          find
              .descendant(of: failure.last, matching: find.text('Try again'))
              .last,
        );
        await tester.pumpAndSettle();
        expect(find.text('Steps not saved yet'), findsNothing);
        expect(server.steps, {_ago(0): 1200});
      },
    );

    testWidgets(
      'Given Health Connect is missing, when the page opens, then it offers to get it',
      (tester) async {
        phone.availability = 'install';
        await open(tester);
        expect(
          find.byKey(const Key('client_health_data_connect')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('client_health_data_install')));
        expect(phone.count('install'), 1);
      },
    );

    testWidgets(
      'Given the permission screen, when it opens, then Android is asked only after the button is pressed and a refusal is explained',
      (tester) async {
        phone.willGrant = {};
        final app = _app();
        addTearDown(app.dispose);
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('Back')),
            ),
            GoRoute(
              path: '/ask',
              builder: (_, _) => const ClientHealthPermissionRequestPage(),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        unawaited(router.push('/ask'));
        await tester.pumpAndSettle();
        expect(phone.count('requestPermissions'), 0);
        await tester.tap(
          find.byKey(const Key('client_health_permission_request_request')),
        );
        await tester.pumpAndSettle();
        expect(phone.count('requestPermissions'), 1);
        expect(find.text('Back'), findsOneWidget);
        expect(find.textContaining('Permission was denied'), findsOneWidget);
        expect(server.requests, isEmpty);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given a 320 px phone with 2x text in $mode, when a connected page scrolls, then everything fits and is readable',
        (tester) async {
          await connected();
          phone
            ..steps.addAll({0: 12345, 1: 8150})
            ..minutes.addAll({0: 30, 1: 45});
          await open(tester, mode: mode, textScale: 2);
          for (var i = 0; i < 9; i++) {
            expect(tester.takeException(), isNull);
            await expectLater(tester, meetsGuideline(textContrastGuideline));
            await tester.drag(
              find.byType(Scrollable).first,
              const Offset(0, -600),
            );
            await tester.pumpAndSettle();
          }
        },
      );
    }
  });
}
