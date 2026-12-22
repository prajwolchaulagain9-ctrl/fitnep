import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase_options.dart';
import '../../model/shared/app_config.dart';

final firebaseInitializationProvider = FutureProvider<void>((ref) async {
  if (AppConfig.useFirebaseEmulators) {
    if (![
      '127.0.0.1',
      'localhost',
      '10.0.2.2',
    ].contains(AppConfig.emulatorHost)) {
      throw StateError('The free demo must use a local emulator host.');
    }
    final options = DefaultFirebaseOptions.currentPlatform;
    final app = Firebase.apps.any((app) => app.name == 'fitnep-demo')
        ? Firebase.app('fitnep-demo')
        : await Firebase.initializeApp(
            name: 'fitnep-demo',
            options: FirebaseOptions(
              apiKey: options.apiKey,
              appId: options.appId,
              messagingSenderId: options.messagingSenderId,
              projectId: 'demo-fitnep',
            ),
          );
    await FirebaseAuth.instanceFor(app: app).useAuthEmulator(
      AppConfig.emulatorHost,
      9099,
      automaticHostMapping: false,
    );
    FirebaseFirestore.instanceFor(app: app).useFirestoreEmulator(
      AppConfig.emulatorHost,
      18080,
      automaticHostMapping: false,
    );
    FirebaseFunctions.instanceFor(
      app: app,
      region: AppConfig.functionsRegion,
    ).useFunctionsEmulator(
      AppConfig.emulatorHost,
      5001,
      automaticHostMapping: false,
    );
    return;
  }
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }

  // Keep a local copy of recent Firestore data so messages the client writes
  // while offline are preserved across restarts and sync back to the server
  // once the connection returns. [settings] must run before the first
  // Firestore use; [firestoreProvider] only resolves after this provider.
  // Enabling persistence is best-effort: if the platform or instance state
  // does not allow it, Firebase initialization must still succeed so the app
  // can sign the user in and open chats.
  try {
    final firestore = FirebaseFirestore.instanceFor(app: _activeApp());
    firestore.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
    );
  } catch (_) {
    // Persistence is best-effort: if it cannot be enabled, Firebase
    // initialization still succeeds so the user can sign in and open chats.
    // The locally queued message store survives restarts via
    // FlutterSecureStorage regardless of Firestore persistence.
  }

  // Initialize Firebase Messaging so FCM device tokens can be registered
  // for support chat escalation notifications. Best-effort: if messaging
  // cannot be initialized, the app continues without push notifications.
  try {
    FirebaseMessaging.instance;
  } catch (_) {
    // Messaging is best-effort; escalation notifications fall back to the
    // notification record which is visible when the dietitian polls.
  }
}, retry: (retryCount, error) => null);

// Read these after firebaseInitializationProvider has completed successfully.
// Teammates can override these providers for feature tests and emulators.
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) {
  // Rebuild when initialization completes if this was read too early.
  ref.watch(firebaseInitializationProvider);
  return FirebaseAuth.instanceFor(app: _activeApp());
});

FirebaseApp _activeApp() =>
    Firebase.app(AppConfig.useFirebaseEmulators ? 'fitnep-demo' : '[DEFAULT]');

final firestoreProvider = Provider<FirebaseFirestore>((ref) {
  ref.watch(firebaseInitializationProvider);
  return FirebaseFirestore.instanceFor(app: _activeApp());
});

final firebaseFunctionsProvider = Provider<FirebaseFunctions>((ref) {
  ref.watch(firebaseInitializationProvider);
  final functions = FirebaseFunctions.instanceFor(
    app: _activeApp(),
    region: AppConfig.functionsRegion,
  );
  if (kDebugMode &&
      !AppConfig.useFirebaseEmulators &&
      AppConfig.functionsEmulatorHost.isNotEmpty) {
    functions.useFunctionsEmulator(
      AppConfig.functionsEmulatorHost,
      AppConfig.functionsEmulatorPort,
      automaticHostMapping: false,
    );
  }
  return functions;
});

/// Firebase Messaging instance for FCM device token management.
final firebaseMessagingProvider = Provider<FirebaseMessaging>((ref) {
  ref.watch(firebaseInitializationProvider);
  return FirebaseMessaging.instance;
});

/// Stream of FCM token refresh events. Emits the new token whenever Firebase
/// generates one (app install, token expiry, etc.).
final fcmTokenRefreshProvider = StreamProvider<String?>((ref) async* {
  final messaging = FirebaseMessaging.instance;
  yield* messaging.onTokenRefresh;
}, retry: (_, _) => null);

/// Stream of notification tap events when the app is opened from the
/// background or terminated state. Emits the [RemoteMessage] data.
final fcmMessageOpenedProvider =
    StreamProvider<RemoteMessage?>((ref) async* {
  yield* FirebaseMessaging.onMessageOpenedApp;
}, retry: (_, _) => null);

/// Registers the current FCM device token for [uid] by storing it in
/// `users/{uid}/fcmTokens/{token}`. Called after sign-in and whenever the
/// token refreshes. Best-effort: failures do not block app startup.
Future<void> registerFcmToken(String uid) async {
  try {
    final messaging = FirebaseMessaging.instance;
    final token = await messaging.getToken();
    if (token == null || token.isEmpty) return;
    await FirebaseFirestore.instanceFor(app: _activeApp())
        .collection('users')
        .doc(uid)
        .collection('fcmTokens')
        .doc(token)
        .set({
          'token': token,
          'created_at': FieldValue.serverTimestamp(),
          'platform': Platform.operatingSystem,
        }, SetOptions(merge: true));
  } catch (_) {
    // Token registration is best-effort; escalation notifications fall back
    // to the notification record visible when the dietitian polls.
  }
}
