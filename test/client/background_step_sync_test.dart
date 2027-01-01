import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fitnep/authentication/data/hosted_session_service.dart';
import 'package:fitnep/authentication/data/session_preference_store.dart';
import 'package:fitnep/client/data/background_step_sync.dart';
import 'package:fitnep/client/data/health_connect_service.dart';
import 'package:fitnep/client/data/health_connection_store.dart';
import 'package:fitnep/client/data/step_history_repository.dart';
import 'package:fitnep/client/models/step_history.dart';
import 'package:fitnep/client/providers/background_step_sync.dart';
import 'package:fitnep/client/providers/client_health_data.dart';
import 'package:fitnep/client/screens/client_health_data_page.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_health_connect.dart';
import '../support/step_history_server.dart';

class _Sessions extends Fake implements HostedSessionService {
  bool ended = false;

  @override
  Future<String?> readExistingFor(String uid) async =>
      ended ? throw StateError('No session.') : 'session';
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
late HealthConnectionStore store;
late _Sessions _sessions;

/// 00:10 on 2 January in Nepal, still 1 January in UTC.
final _now = DateTime.utc(2027, 1, 1, 18, 25);

AuthorizationRepository get _api =>
    AuthorizationRepository(server.client(), _Firestore());

Future<BackgroundStepSyncResult> _run({
  Future<void> Function()? checkSession,
}) => saveStepsInBackground(
  uid: 'client',
  checkSession: checkSession ?? () async {},
  preferences: const SecureSessionPreferenceStore(),
  store: store,
  phone: const HealthConnectService(),
  history: StepHistoryRepository(_api),
  now: () => _now,
);

ProviderContainer _app() => ProviderContainer(
  retry: (_, _) => null,
  overrides: [
    healthDataOwnerProvider.overrideWith((ref) => ref.watch(_owner)),
    authorizationRepositoryProvider.overrideWithValue(_api),
    hostedSessionServiceProvider.overrideWithValue(_sessions),
  ],
);

Future<ProviderContainer> _openPage(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 4000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final app = _app();
  addTearDown(app.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: app,
      child: MaterialApp(
        theme: AppTheme.light,
        home: const ClientHealthDataPage(clientId: 'client'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    phone = FakeHealthConnect()..granted = {'steps', 'activity'};
    server = StepHistoryServer();
    store = HealthConnectionStore();
    _sessions = _Sessions();
  });

  // Nepal's date differs from UTC in the evening. Repeating a run must give
  // the same totals under the same installation, never more.
  test('Given two runs just after Nepal midnight, when steps are saved, then yesterday and today keep their whole totals', () async {
    await store.setConnected('client', connected: true);
    phone
      ..now = _now
      ..steps.addAll({0: 40, 1: 8150, 2: 9000})
      ..minutes[0] = 5;
    expect(await _run(), BackgroundStepSyncResult.done);
    expect(await _run(), BackgroundStepSyncResult.done);
    expect(phone.readFrom, DateTime.utc(2026, 12, 31, 18, 15));
    expect(server.steps, {'2027-01-02': 40, '2027-01-01': 8150});
    expect(server.uploads, hasLength(2));
    expect(await store.lastStepSync('client'), _now);
    expect(await store.lastStepSync('other'), isNull);
    expect(
      server.uploads.map((body) => body['installation_id']).toSet(),
      hasLength(1),
    );
    final day = (server.uploads.first['days'] as List).first as Map;
    expect(day.keys, {'date', 'steps', 'observed_at'});
  });

  test('Given missing or invalid step counts, when background sync runs, then nothing is sent', () async {
    await store.setConnected('client', connected: true);
    phone
      ..now = _now
      ..minutes[0] = 5
      ..steps[1] = maxDailySteps + 1;
    expect(await _run(), BackgroundStepSyncResult.done);
    expect(server.log, isEmpty);
  });

  // A temporary failure is worth repeating. A refusal is not, and must never
  // be answered with a new session.
  test('Given a background sync failure, when the worker handles it, then only temporary failures are retried', () async {
    await store.setConnected('client', connected: true);
    phone
      ..now = _now
      ..steps[0] = 40;
    for (final (status, code, expected) in const [
      (503, 'activity-busy', BackgroundStepSyncResult.retry),
      (401, 'session-ended', BackgroundStepSyncResult.stop),
      (403, 'permission-denied', BackgroundStepSyncResult.stop),
      (400, 'invalid', BackgroundStepSyncResult.done),
    ]) {
      server.refusals.add((status, code));
      expect(await _run(), expected, reason: '$status');
    }
    expect(await store.lastStepSync('client'), isNull);
    server.lost.add('PUT');
    expect(await _run(), BackgroundStepSyncResult.retry);
    phone.readFailure = PlatformException(code: 'failed');
    expect(await _run(), BackgroundStepSyncResult.retry);
  });

  test('Given an expired session, when background step sync runs, then no health data is read', () async {
    await store.setConnected('client', connected: true);
    expect(
      await _run(checkSession: () async => throw StateError('Ended.')),
      BackgroundStepSyncResult.stop,
    );
    expect(phone.calls, isEmpty);
  });

  // Reading takes time, and the client can be signed out meanwhile.
  test('Given a background step read, when the session ends before upload, then nothing is sent', () async {
    await store.setConnected('client', connected: true);
    phone
      ..now = _now
      ..steps[0] = 40;
    final result = await _run(
      checkSession: () async {
        if (phone.count('readDays') > 0) throw StateError('Ended.');
      },
    );
    expect(result, BackgroundStepSyncResult.stop);
    expect(phone.count('readDays'), 1);
    expect(server.log, isEmpty);
  });

  // The open app can disconnect while a background run is reading.
  test('Given background step sync, when the client disconnects before or during a read, then uploads stop and the choice persists', () async {
    await store.setConnected('client', connected: true);
    phone
      ..now = _now
      ..steps[0] = 40;
    var checks = 0;
    final result = await _run(
      checkSession: () async {
        if (checks++ == 0) {
          await store.setConnected('client', connected: false);
        }
      },
    );
    expect(result, BackgroundStepSyncResult.stop);
    expect(phone.count('readDays'), 1);
    expect(await _run(), BackgroundStepSyncResult.stop);
    expect(phone.count('readDays'), 1);
    expect(server.log, isEmpty);
    expect((await store.read('client'))!.connected, isFalse);
  });

  // Android keeps its schedule after the app closes, so every way to stop must
  // remove it.
  test('Given the client allows background saving, when they disconnect, refuse or sign out, then Android stops running it', () async {
    final app = _app();
    addTearDown(app.dispose);
    app.listen(backgroundStepSyncProvider, (_, _) {}, fireImmediately: true);
    final connection = app.read(clientHealthDataConnectedProvider.notifier);
    await connection.connect();
    await _settle();
    expect(phone.scheduled, isFalse);
    expect(phone.count('requestBackground'), 0);

    await app.read(backgroundStepSyncProvider.notifier).allow();
    await _settle();
    expect(phone.scheduled, isTrue);

    await connection.disconnect();
    await _settle();
    expect(phone.scheduled, isFalse);

    await connection.connect();
    await _settle();
    expect(phone.scheduled, isTrue);

    // The answer of an older check arrives after the client disconnected.
    phone.backgroundGate = Completer();
    app.invalidate(backgroundStepSyncProvider);
    await _settle();
    await connection.disconnect();
    await _settle();
    phone.backgroundGate!.complete();
    await _settle();
    expect(phone.scheduled, isFalse);
    await connection.connect();
    await _settle();
    expect(phone.scheduled, isTrue);

    phone.background = 'denied';
    app.invalidate(backgroundStepSyncProvider);
    await _settle();
    expect(phone.scheduled, isFalse);

    phone.background = 'granted';
    app.invalidate(backgroundStepSyncProvider);
    await _settle();
    expect(phone.scheduled, isTrue);
    app.read(_owner.notifier).signIn(null);
    await _settle();
    expect(phone.scheduled, isFalse);
  });

  // "Background saving is on" must never be shown while nothing is scheduled.
  testWidgets(
    'Given background saving, when login is temporary or sync fails, then Health Data shows off or stopped respectively',
    (tester) async {
      phone
        ..steps[0] = 1234
        ..now = _now
        ..background = 'granted';
      await tester.runAsync(
        () => store.setConnected('client', connected: true),
      );
      final app = await _openPage(tester);
      Finder notice(String name) =>
          find.byKey(Key('client_health_data_background_$name'));
      expect(notice('on'), findsOneWidget);
      expect(phone.scheduled, isTrue);

      // The client signs in again without Remember me.
      app.read(_owner.notifier).signIn(null);
      await tester.pumpAndSettle();
      const preferences = SecureSessionPreferenceStore();
      await tester.runAsync(() => preferences.writeRememberSession(false));
      app.read(_owner.notifier).signIn('client');
      await tester.pumpAndSettle();
      expect(notice('not_remembered'), findsOneWidget);
      expect(notice('on'), findsNothing);
      expect(notice('allow'), findsNothing);
      expect(phone.scheduled, isFalse);
      // A run that Android had already started stops too.
      final reads = phone.count('readDays');
      expect(await tester.runAsync(_run), BackgroundStepSyncResult.stop);
      expect(phone.count('readDays'), reads);

      await tester.runAsync(() => preferences.writeRememberSession(true));
      app.invalidate(backgroundStepSyncProvider);
      await tester.pumpAndSettle();
      expect(notice('on'), findsOneWidget);

      // No session to save with, or Android refused the schedule.
      for (final fail in [
        () => _sessions.ended = true,
        () => phone.scheduleFailure = PlatformException(code: 'failed'),
      ]) {
        fail();
        app.invalidate(backgroundStepSyncProvider);
        await tester.pumpAndSettle();
        expect(notice('stopped'), findsOneWidget);
        expect(notice('on'), findsNothing);
        expect(phone.scheduled, isFalse);
        _sessions.ended = false;
        phone.scheduleFailure = null;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(notice('on'), findsOneWidget);
        expect(phone.scheduled, isTrue);
      }
    },
  );

  // The session and Android's permission can end while FitNep is away.
  testWidgets(
    'Given an open Health Data page, when the client returns, then background saving is checked again',
    (tester) async {
      phone.background = 'granted';
      await tester.runAsync(
        () => store.setConnected('client', connected: true),
      );
      await _openPage(tester);
      Finder notice(String name) =>
          find.byKey(Key('client_health_data_background_$name'));
      Future<void> leaveAndReturn(VoidCallback whileAway) async {
        // The order in which a phone reports them.
        const leaving = [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ];
        leaving.forEach(tester.binding.handleAppLifecycleStateChanged);
        whileAway();
        const returning = [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ];
        returning.forEach(tester.binding.handleAppLifecycleStateChanged);
        await tester.pumpAndSettle();
      }

      expect(notice('on'), findsOneWidget);
      for (final (end, restore, shown) in [
        (
          () => _sessions.ended = true,
          () => _sessions.ended = false,
          'stopped',
        ),
        (
          () => phone.background = 'denied',
          () => phone.background = 'granted',
          'off',
        ),
      ]) {
        await leaveAndReturn(end);
        expect(notice(shown), findsOneWidget);
        expect(notice('on'), findsNothing);
        expect(phone.scheduled, isFalse);

        await leaveAndReturn(restore);
        expect(notice('on'), findsOneWidget);
        expect(phone.scheduled, isTrue);
      }
    },
  );

  testWidgets(
    'Given a previous reading, when a refresh fails, then Health Data keeps it and offers background saving',
    (tester) async {
      phone.steps[0] = 1234;
      await tester.runAsync(
        () => HealthConnectionStore().setConnected('client', connected: true),
      );
      final app = await _openPage(tester);
      expect(find.text('Recent activity'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('client_health_data_background_allow')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('client_health_data_background_on')),
        findsOneWidget,
      );

      phone.readFailure = PlatformException(code: 'failed');
      app.invalidate(healthDataRecordsProvider);
      await tester.pumpAndSettle();
      expect(find.text('Could not refresh health data'), findsOneWidget);
      expect(find.text('Recent activity'), findsOneWidget);

      // Nothing read before may stay visible after disconnecting.
      await app.read(clientHealthDataConnectedProvider.notifier).disconnect();
      await tester.pumpAndSettle();
      expect(find.text('Recent activity'), findsNothing);
      expect(phone.scheduled, isFalse);
    },
  );
}
