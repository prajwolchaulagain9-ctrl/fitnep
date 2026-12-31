import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';

const _hcTag = 'HealthConnect';

/// The result of checking Health Connect availability and permissions.
enum HealthConnectStatus {
  /// Health Connect is not available on this device (app not installed or
  /// unsupported Android version).
  unavailable,

  /// Health Connect is available but no permissions have been granted yet.
  notRequested,

  /// Some but not all requested permissions were granted.
  partiallyGranted,

  /// All requested permissions (steps and activity) were granted.
  granted,

  /// The permission request failed for an unexpected reason.
  error,

  /// The client denied all requested permissions.
  denied,
}

/// Dedicated service for Android Health Connect integration.
///
/// All Health Connect logic lives here so UI widgets never contain platform
/// permission code. The service talks to the native Android plugin through a
/// Flutter method channel.
///
/// Real Health Connect integration: this contacts the Android system. It does
/// not fabricate readings. If Health Connect is unavailable or permissions are
/// denied, the service reports that state truthfully.
class HealthConnectService {
  HealthConnectService();

  static const _channel = MethodChannel('fitnep/health_connect');
  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Whether Health Connect is available on this device.
  Future<bool> isAvailable() async {
    if (!_supported) return false;
    debugPrint('$_hcTag · isAvailable → calling native');
    try {
      final available =
          await _channel.invokeMethod<bool>('isAvailable') == true;
      debugPrint('$_hcTag · isAvailable → native response: $available');
      return available;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · isAvailable → PlatformException: ${e.message}');
      return false;
    }
  }

  /// The current permission status for steps and activity data.
  Future<HealthConnectStatus> getStatus() async {
    if (!_supported) return HealthConnectStatus.unavailable;
    debugPrint('$_hcTag · getStatus → calling native getPermissionStatus');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getPermissionStatus',
      );
      if (result == null) {
        debugPrint('$_hcTag · getStatus → native response: null');
        return HealthConnectStatus.notRequested;
      }

      final granted =
          (result['granted'] as List<dynamic>?)?.cast<String>().toList() ??
          <String>[];
      final denied =
          (result['denied'] as List<dynamic>?)?.cast<String>().toList() ??
          <String>[];
      debugPrint(
        '$_hcTag · getStatus → native response: granted=$granted denied=$denied',
      );

      if (granted.isNotEmpty && denied.isEmpty) {
        debugPrint('$_hcTag · getStatus → parsed: granted');
        return HealthConnectStatus.granted;
      }
      if (granted.isNotEmpty && denied.isNotEmpty) {
        debugPrint('$_hcTag · getStatus → parsed: partiallyGranted');
        return HealthConnectStatus.partiallyGranted;
      }
      if (denied.isNotEmpty) {
        debugPrint(
          '$_hcTag · getStatus → parsed: notRequested (denied non-empty)',
        );
        return HealthConnectStatus.notRequested;
      }
      debugPrint('$_hcTag · getStatus → parsed: notRequested');
      return HealthConnectStatus.notRequested;
    } on MissingPluginException {
      return HealthConnectStatus.unavailable;
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · getStatus → PlatformException: ${e.message}');
      return HealthConnectStatus.error;
    }
  }

  /// Requests Health Connect permissions for steps and activity data.
  ///
  /// Returns the outcome of the request. The system permission dialog is shown
  /// to the user; this method only returns after the user responds.
  Future<HealthConnectStatus> requestPermissions() async {
    if (!_supported) return HealthConnectStatus.unavailable;
    debugPrint('$_hcTag · requestPermissions → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'requestPermissions',
      );
      final outcome = result?['outcome'] as String?;
      final granted =
          (result?['granted'] as List<dynamic>?)?.cast<String>().toList() ??
          <String>[];
      final denied =
          (result?['denied'] as List<dynamic>?)?.cast<String>().toList() ??
          <String>[];
      debugPrint(
        '$_hcTag · requestPermissions → native response: outcome=$outcome granted=$granted denied=$denied',
      );
      switch (outcome) {
        case 'granted':
          debugPrint('$_hcTag · requestPermissions → parsed: granted');
          return HealthConnectStatus.granted;
        case 'denied':
          debugPrint('$_hcTag · requestPermissions → parsed: denied');
          return HealthConnectStatus.denied;
        default:
          debugPrint('$_hcTag · requestPermissions → parsed: notRequested');
          return HealthConnectStatus.notRequested;
      }
    } on MissingPluginException {
      return HealthConnectStatus.unavailable;
    } on PlatformException catch (e) {
      debugPrint(
        '$_hcTag · requestPermissions → PlatformException: ${e.message}',
      );
      return HealthConnectStatus.error;
    }
  }

  /// Revokes Health Connect permissions.
  ///
  /// Returns true if the revocation request was sent to the system. On Android
  /// there is no public API to programmatically revoke Health Connect
  /// permissions, so this returns false and the client must revoke permission
  /// through the Android Health Connect settings. FitNep stops its own reads
  /// regardless of the return value.
  Future<bool> revokePermissions() async {
    if (!_supported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('revokePermissions');
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (_) {
      return false;
    }
  }

  /// Whether background read of Health Connect data is supported on this
  /// device.
  ///
  /// Returns true when the installed Health Connect app supports the
  /// `FEATURE_READ_HEALTH_DATA_IN_BACKGROUND` feature. Returns false when
  /// Health Connect is unavailable, the feature is not supported, or the
  /// platform call fails.
  Future<bool> isBackgroundReadSupported() async {
    if (!_supported) return false;
    debugPrint('$_hcTag · isBackgroundReadSupported → calling native');
    try {
      final supported =
          await _channel.invokeMethod<bool>('isBackgroundReadSupported') == true;
      debugPrint('$_hcTag · isBackgroundReadSupported → native response: $supported');
      return supported;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · isBackgroundReadSupported → PlatformException: ${e.message}');
      return false;
    }
  }

  /// The current background-read permission status for Health Connect data.
  ///
  /// Returns a map with `granted` and `denied` lists. Background reads require
  /// both the `READ_HEALTH_DATA_IN_BACKGROUND` manifest permission and the
  /// Health Connect background-read permission granted through the system.
  Future<Map<String, List<String>>> getBackgroundReadPermissionStatus() async {
    if (!_supported) return {'granted': <String>[], 'denied': <String>[]};
    debugPrint('$_hcTag · getBackgroundReadPermissionStatus → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getBackgroundReadPermissionStatus',
      );
      if (result == null) {
        return {'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
      }
      final granted =
          (result['granted'] as List<dynamic>?)?.cast<String>().toList() ??
              <String>[];
      final denied =
          (result['denied'] as List<dynamic>?)?.cast<String>().toList() ??
              <String>[];
      debugPrint(
        '$_hcTag · getBackgroundReadPermissionStatus → native response: granted=$granted denied=$denied',
      );
      return {'granted': granted, 'denied': denied};
    } on MissingPluginException {
      return {'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · getBackgroundReadPermissionStatus → PlatformException: ${e.message}');
      return {'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
    }
  }

  /// Requests Health Connect background-read permission.
  ///
  /// Returns a map with `outcome`, `granted`, and `denied`. The system
  /// permission dialog is shown to the user; this method only returns after
  /// the user responds. Background read permission requires the
  /// `READ_HEALTH_DATA_IN_BACKGROUND` manifest permission to be declared.
  Future<Map<String, List<String>>> requestBackgroundReadPermission() async {
    if (!_supported) return {'outcome': ['denied'], 'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
    debugPrint('$_hcTag · requestBackgroundReadPermission → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'requestBackgroundReadPermission',
      );
      final outcome = result?['outcome'] as String?;
      final granted =
          (result?['granted'] as List<dynamic>?)?.cast<String>().toList() ??
              <String>[];
      final denied =
          (result?['denied'] as List<dynamic>?)?.cast<String>().toList() ??
              <String>[];
      debugPrint(
        '$_hcTag · requestBackgroundReadPermission → native response: outcome=$outcome granted=$granted denied=$denied',
      );
      switch (outcome) {
        case 'granted':
          return {'outcome': ['granted'], 'granted': granted, 'denied': denied};
        case 'denied':
          return {'outcome': ['denied'], 'granted': granted, 'denied': denied};
        default:
          return {'outcome': ['notRequested'], 'granted': granted, 'denied': denied};
      }
    } on MissingPluginException {
      return {'outcome': ['denied'], 'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · requestBackgroundReadPermission → PlatformException: ${e.message}');
      return {'outcome': ['denied'], 'granted': <String>[], 'denied': <String>['READ_HEALTH_DATA_IN_BACKGROUND']};
    }
  }

  /// Reads today's step count from Health Connect.
  Future<Map<String, dynamic>?> readSteps() async {
    debugPrint('$_hcTag · readSteps → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'readSteps',
      );
      debugPrint('$_hcTag · readSteps → native response: $result');
      return result?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · readSteps → PlatformException: ${e.message}');
      return null;
    }
  }

  /// Reads today's active minutes from Health Connect exercise sessions.
  Future<Map<String, dynamic>?> readActivity() async {
    debugPrint('$_hcTag · readActivity → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'readActivity',
      );
      debugPrint('$_hcTag · readActivity → native response: $result');
      return result?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · readActivity → PlatformException: ${e.message}');
      return null;
    }
  }

  /// Reads today's total distance from Health Connect distance records.
  ///
  /// Returns the total distance in **meters** under the key
  /// `"totalDistanceMeters"`, along with `"recordCount"` and `"source"`.
  /// Returns null when the platform call fails.
  Future<Map<String, dynamic>?> readDistance() async {
    debugPrint('$_hcTag · readDistance → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'readDistance',
      );
      debugPrint('$_hcTag · readDistance → native response: $result');
      return result?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · readDistance → PlatformException: ${e.message}');
      return null;
    }
  }

  /// Reads today's total active calories burned from Health Connect.
  ///
  /// Returns the total active calories in **kcal** under the key
  /// `"totalActiveCaloriesKcal"`, along with `"recordCount"` and `"source"`.
  /// Returns null when the platform call fails.
  Future<Map<String, dynamic>?> readCalories() async {
    debugPrint('$_hcTag · readCalories → calling native');
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'readCalories',
      );
      debugPrint('$_hcTag · readCalories → native response: $result');
      return result?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      debugPrint('$_hcTag · readCalories → PlatformException: ${e.message}');
      return null;
    }
  }
}
