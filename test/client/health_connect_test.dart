import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fitnep/client/models/step_history.dart';
import 'package:fitnep/client/data/health_connection_store.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/client/data/health_data_repository.dart';
import 'package:fitnep/client/providers/client_health_data.dart';
import 'package:fitnep/client/providers/step_upload.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_health_connect.dart';
import '../support/step_history_server.dart';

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

  // The server replaces a day's total, so parts must never be sent. A real 0
  // is sent, a day without data is left out, and activity minutes stay on the
  // phone.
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

  test('Given saved steps, when a refresh has no changes, then the last sync stays the same until history is cleared', () async {
    phone.steps[0] = 1200;
    final app = _open();
    await _connect(app);
    final store = HealthConnectionStore();
    final saved = await store.lastStepSync('client');
    expect(saved, isNotNull);
    await _readAgain(app);
    expect(server.uploads, hasLength(1));
    expect(await store.lastStepSync('client'), saved);
    await store.forgetSent('client');
    expect(await store.lastStepSync('client'), isNull);
  });

  // Disconnecting is the client's own choice and counts even while Android
  // still allows reading. It must not delete saved history.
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

  // Health Connect belongs to the phone, not to an account: another person
  // signing in must not receive or upload these steps.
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
}
