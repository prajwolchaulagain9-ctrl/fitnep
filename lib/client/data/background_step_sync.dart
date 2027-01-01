import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authentication/data/hosted_session_service.dart';
import '../../authentication/data/session_preference_store.dart';
import '../../authentication/providers/authentication_controller.dart';
import '../../shared/app_config.dart';
import '../../shared/data/api_client.dart';
import '../../shared/data/authorization_repository.dart';
import '../../shared/data/backend_resolver.dart';
import '../../shared/data/firebase_providers.dart';
import '../../shared/data/token_storage.dart';
import '../../shared/nepal_time.dart';
import '../models/step_history.dart';
import 'health_connect_service.dart';
import 'health_connection_store.dart';
import 'step_history_repository.dart';

/// What `HealthConnectSyncWorker.kt` does next, by these names.
enum BackgroundStepSyncResult {
  /// Run again after the normal period.
  done,

  /// Something temporary failed. Android repeats the run a few times.
  retry,

  /// Nothing can be saved until the client opens FitNep again.
  stop,
}

/// Runs without the app's screens, started by Android. It only uses the session
/// that the open app left behind: it never starts or renews one and never signs
/// the client out. A server with sessions therefore accepts steps only until
/// that session ends; the open app saves the rest.
Future<void> runBackgroundStepSync() async {
  const channel = MethodChannel('fitnep/step_sync');
  final app = ProviderContainer();
  ApiClient? client;
  var result = BackgroundStepSyncResult.retry;
  try {
    await app.read(firebaseInitializationProvider.future);
    final auth = app.read(firebaseAuthProvider);
    final uid = auth.currentUser?.uid;
    if (uid == null || AppConfig.healthDataMockEnabled) {
      result = BackgroundStepSyncResult.stop;
    } else {
      final sessions = app.read(hostedSessionServiceProvider);
      final api = client = ApiClient(
        tokenStorage: TokenStorage(auth: auth, expectedUid: uid),
        sessionId: () => sessions.readExistingFor(uid),
        resolveBackend: app.read(backendResolverProvider).resolve,
      );
      result = await saveStepsInBackground(
        uid: uid,
        checkSession: () async {
          if (auth.currentUser?.uid != uid) throw StateError('Signed out.');
          await sessions.readExistingFor(uid);
        },
        preferences: app.read(sessionPreferenceStoreProvider),
        store: app.read(healthConnectionStoreProvider),
        phone: app.read(healthConnectServiceProvider),
        history: StepHistoryRepository(
          AuthorizationRepository(api.dio, app.read(firestoreProvider)),
        ),
      );
    }
  } catch (_) {
    // Retried. Never logged: an error could name the client.
  } finally {
    client?.dio.close(force: true);
    app.dispose();
  }
  await channel.invokeMethod<void>('finished', result.name);
}

/// Saves the whole totals of today and yesterday in Nepal, so that yesterday
/// also gets its final total. Earlier days wait for the open app.
///
/// It never changes the client's saved choice. The open app may change it at
/// the same moment, and a disconnection must win.
Future<BackgroundStepSyncResult> saveStepsInBackground({
  required String uid,

  /// Throws a [StateError] without a signed-in client and an open session.
  required Future<void> Function() checkSession,
  required SessionPreferenceStore preferences,
  required HealthConnectionStore store,
  required HealthConnectService phone,
  required StepHistoryRepository history,
  DateTime Function() now = DateTime.now,
}) async {
  Future<HealthConnection?> connection() async {
    // Without "Remember me", a closed app no longer acts for the client.
    if (await preferences.readRememberSession() == false) return null;
    final choice = await store.read(uid);
    return choice?.connected == true ? choice : null;
  }

  try {
    if (await connection() == null) return BackgroundStepSyncResult.stop;
    await checkSession();
    final reading = await phone.readDays(
      nepalWallClockToUtc(nepalToday(now()).subtract(const Duration(days: 1))),
    );
    final days = [
      for (final day in reading.days)
        if (day.steps case final steps? when isValidDailySteps(steps))
          (
            date: stepHistoryDate(nepalToday(day.start)),
            steps: steps,
            observedAt: reading.observedAt,
          ),
    ];
    if (days.isEmpty) return BackgroundStepSyncResult.done;

    // The client may have disconnected or signed out while this was reading.
    final choice = await connection();
    if (choice == null) return BackgroundStepSyncResult.stop;
    await checkSession();
    // Safe to repeat after a lost answer: each day is a whole total.
    await history.upload(uid, choice.installationId, days);
    await store.recordStepSync(uid, now());
    return BackgroundStepSyncResult.done;
  } on StateError {
    return BackgroundStepSyncResult.stop;
  } on AuthorizationRequestFailure catch (failure) {
    final status = failure.statusCode;
    if (failure.isAccessDenied) return BackgroundStepSyncResult.stop;
    return status == null || status == 429 || status >= 500
        ? BackgroundStepSyncResult.retry
        // The same request would be refused again.
        : BackgroundStepSyncResult.done;
  } catch (_) {
    return BackgroundStepSyncResult.retry;
  }
}
