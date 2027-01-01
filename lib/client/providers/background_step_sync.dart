import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../authentication/data/hosted_session_service.dart';
import '../../authentication/providers/authentication_controller.dart';
import '../../shared/app_config.dart';
import '../data/health_connect_service.dart';
import 'client_health_data.dart';

export '../data/health_connect_service.dart' show HealthBackgroundAccess;

enum BackgroundSaving {
  /// Android has stored the schedule.
  on,

  /// The client has not allowed it.
  notAllowed,

  /// The client signed in without "Remember me", so a closed FitNep does
  /// nothing for them.
  notRemembered,

  /// This phone's Health Connect has no reading in the background.
  unsupported,
}

/// Whether FitNep saves steps while it is closed. Also keeps Android's schedule
/// right, so that [BackgroundSaving.on] is only ever said while it is scheduled.
/// An error means that it is not. Null while there are no steps to save: not
/// connected, signed out, or steps not allowed.
final backgroundStepSyncProvider =
    AsyncNotifierProvider<BackgroundStepSync, BackgroundSaving?>(
      BackgroundStepSync.new,
    );

class BackgroundStepSync extends AsyncNotifier<BackgroundSaving?> {
  @override
  Future<BackgroundSaving?> build() async {
    // This build's own ref: the getter returns the one of the newest build.
    final ref = this.ref;
    final uid = ref.watch(healthDataOwnerProvider);
    final hasSteps =
        ref.watch(healthPermissionsProvider).contains(HealthPermission.steps) &&
        !AppConfig.healthDataMockEnabled;
    final phone = ref.watch(healthConnectServiceProvider);
    if (uid == null || !hasSteps) {
      await phone.cancelSync();
      return null;
    }
    // The permission can change in Android's settings, and a run that had to
    // stop is scheduled again here.
    final lifecycle = AppLifecycleListener(
      onResume: () {
        if (ref.mounted) ref.invalidateSelf();
      },
    );
    ref.onDispose(lifecycle.dispose);
    try {
      final saving = await _check(ref, phone, uid);
      // A newer build decides when something changed meanwhile.
      if (!ref.mounted) return saving;
      if (saving == BackgroundSaving.on) {
        await phone.scheduleSync();
      } else {
        await phone.cancelSync();
      }
      return saving;
    } catch (_) {
      if (ref.mounted) await phone.cancelSync();
      rethrow;
    }
  }

  /// The same conditions as a run has to meet in `saveStepsInBackground`.
  static Future<BackgroundSaving> _check(
    Ref ref,
    HealthConnectService phone,
    String uid,
  ) async {
    final preferences = ref.read(sessionPreferenceStoreProvider);
    final sessions = ref.read(hostedSessionServiceProvider);
    final access = await phone.getBackgroundAccess();
    if (access == HealthBackgroundAccess.unsupported) {
      return BackgroundSaving.unsupported;
    }
    if (await preferences.readRememberSession() == false) {
      return BackgroundSaving.notRemembered;
    }
    if (access == HealthBackgroundAccess.denied) {
      return BackgroundSaving.notAllowed;
    }
    // Throws without a saved session for this client.
    await sessions.readExistingFor(uid);
    return BackgroundSaving.on;
  }

  /// Shows Android's permission screen. Only after the client chose to.
  Future<HealthBackgroundAccess> allow() async {
    final access = await ref
        .read(healthConnectServiceProvider)
        .requestBackgroundAccess();
    if (ref.mounted) ref.invalidateSelf();
    return access;
  }
}
