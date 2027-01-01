import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final healthConnectServiceProvider = Provider<HealthConnectService>(
  (ref) => const HealthConnectService(),
);

/// What FitNep may ask to read, by the names of `HealthConnectReader.kt`.
enum HealthPermission { steps, activity, distance, calories }

/// Whether FitNep may read Health Connect while it is closed, by the names of
/// `HealthConnectReader.kt`.
enum HealthBackgroundAccess { unsupported, denied, granted }

/// The status with exactly what the client allows. [allowed] is empty unless
/// the status is connected.
typedef HealthConnectAccess = ({
  HealthConnectStatus status,
  Set<HealthPermission> allowed,
});

/// Whether FitNep can read the client's activity from Health Connect.
enum HealthConnectStatus {
  /// This phone cannot run Health Connect.
  unavailable,

  /// The Health Connect app must be installed or updated first (Android 13 and
  /// older).
  needsInstall,

  /// The client has not connected FitNep, has disconnected it, or took the
  /// permission away again.
  notRequested,

  /// Something may be read, but not both steps and activity.
  partiallyGranted,

  /// Steps and activity may be read. Distance and active calories are extras
  /// that the client may leave out.
  granted,

  /// Health Connect did not answer.
  error,

  /// The client was asked and allowed nothing.
  denied;

  /// Whether FitNep reads anything in this state.
  bool get isConnected => this == granted || this == partiallyGranted;
}

/// What one 24-hour day holds in Health Connect. Null means that nothing was
/// recorded or that FitNep may not read it, never 0.
typedef HealthConnectDay = ({
  DateTime start,
  int? steps,
  int? activeMinutes,
  double? distanceMeters,
  double? activeCaloriesKcal,
});

/// The days read at [observedAt], by the phone's clock.
typedef HealthConnectReading = ({
  DateTime observedAt,
  List<HealthConnectDay> days,
});

/// The method channel to Android Health Connect
/// (`health_connect/HealthConnectPlugin.kt`). It only reads, and reports what
/// Health Connect answers. Other platforms have no such channel.
class HealthConnectService {
  const HealthConnectService();

  static const channel = MethodChannel('fitnep/health_connect');

  /// Whether Health Connect can be used, whatever the permissions.
  Future<HealthConnectStatus?> _obstacle() async =>
      switch (await channel.invokeMethod<String>('availability')) {
        'available' => null,
        'install' => HealthConnectStatus.needsInstall,
        _ => HealthConnectStatus.unavailable,
      };

  /// The current permissions. Never asks the client anything.
  Future<HealthConnectAccess> getAccess() => _access('granted');

  /// Shows Android's permission screen and returns once the client answered.
  /// After repeated refusals Android may stop showing it, depending on its
  /// version and permission behaviour. The client may then need to open Health
  /// Connect settings.
  Future<HealthConnectAccess> requestPermissions() async {
    final access = await _access('requestPermissions');
    return access.status == HealthConnectStatus.notRequested
        ? _nothing(HealthConnectStatus.denied)
        : access;
  }

  static HealthConnectAccess _nothing(HealthConnectStatus status) =>
      (status: status, allowed: const {});

  Future<HealthConnectAccess> _access(String method) async {
    try {
      if (await _obstacle() case final obstacle?) return _nothing(obstacle);
      final names = await channel.invokeListMethod<String>(method) ?? [];
      final allowed = {
        for (final permission in HealthPermission.values)
          if (names.contains(permission.name)) permission,
      };
      if (allowed.isEmpty) return _nothing(HealthConnectStatus.notRequested);
      return (
        status:
            allowed.contains(HealthPermission.steps) &&
                allowed.contains(HealthPermission.activity)
            ? HealthConnectStatus.granted
            : HealthConnectStatus.partiallyGranted,
        allowed: allowed,
      );
    } on MissingPluginException {
      return _nothing(HealthConnectStatus.unavailable);
    } on PlatformException {
      return _nothing(HealthConnectStatus.error);
    }
  }

  /// Totals of 24-hour days from [start] until now. Health Connect counts a
  /// walk once when several apps recorded it; never add its records up here.
  Future<HealthConnectReading> readDays(DateTime start) async {
    final answer = await channel.invokeMapMethod<String, Object?>('readDays', {
      'start': start.millisecondsSinceEpoch,
    });
    if (answer case {
      'observed': final int observed,
      'days': final List<Object?> days,
    }) {
      return (
        observedAt: _instant(observed),
        days: [
          for (final day in days)
            if (day case {
              'start': final int start,
              'steps': final int? steps,
              'active_minutes': final int? activeMinutes,
              'distance_meters': final double? distanceMeters,
              'active_calories_kcal': final double? activeCaloriesKcal,
            })
              (
                start: _instant(start),
                steps: steps,
                activeMinutes: activeMinutes,
                distanceMeters: distanceMeters,
                activeCaloriesKcal: activeCaloriesKcal,
              )
            else
              throw const FormatException('Invalid Health Connect day.'),
        ],
      );
    }
    throw const FormatException('Invalid Health Connect answer.');
  }

  /// Asks the client nothing.
  Future<HealthBackgroundAccess> getBackgroundAccess() =>
      _background('background');

  /// Shows Android's permission screen for reading in the background.
  Future<HealthBackgroundAccess> requestBackgroundAccess() =>
      _background('requestBackground');

  Future<HealthBackgroundAccess> _background(String method) async {
    try {
      final name = await channel.invokeMethod<String>(method);
      return HealthBackgroundAccess.values.asNameMap()[name] ??
          HealthBackgroundAccess.unsupported;
    } on MissingPluginException {
      return HealthBackgroundAccess.unsupported;
    }
  }

  /// Saves steps regularly while FitNep is closed. Calling it again keeps the
  /// existing schedule.
  Future<void> scheduleSync() => _schedule('scheduleSync');

  Future<void> cancelSync() => _schedule('cancelSync');

  Future<void> _schedule(String method) async {
    try {
      await channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Other platforms have no background work.
    }
  }

  static DateTime _instant(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  /// Opens FitNep's permissions in Health Connect. False when it cannot.
  Future<bool> openSettings() => _open('openSettings');

  /// Opens Health Connect in the Play Store. False when it cannot.
  Future<bool> install() => _open('install');

  Future<bool> _open(String method) async {
    try {
      return await channel.invokeMethod<bool>(method) == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
