import 'dart:async';

import 'package:fitnep/client/data/health_connect_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone's Health Connect behind the real method channel, for tests only. It
/// answers like `HealthConnectPlugin.kt`.
class FakeHealthConnect {
  FakeHealthConnect() {
    _messenger.setMockMethodCallHandler(HealthConnectService.channel, _answer);
    addTearDown(
      () => _messenger.setMockMethodCallHandler(
        HealthConnectService.channel,
        null,
      ),
    );
  }

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  String availability = 'available';

  /// What Android allows now.
  Set<String> granted = {};

  /// What the client allows on Android's permission screen.
  Set<String> willGrant = {'steps', 'activity'};

  /// Steps and activity minutes by how many Nepal days ago they were made. A
  /// day without an entry has no data.
  final steps = <int, int>{};
  final minutes = <int, int>{};

  /// Metres and kilocalories, by days ago as above.
  final distance = <int, double>{};
  final calories = <int, double>{};

  /// The instant of every reading. Real time when null.
  DateTime? now;
  PlatformException? failure;

  /// Fails only the readings; the status still answers.
  PlatformException? readFailure;

  /// Readings and permission screens wait for it when set.
  Completer<void>? gate;

  /// Reading while FitNep is closed, and what the client answers when asked.
  String background = 'denied';
  String backgroundAnswer = 'granted';

  /// The answer about it waits for this when set.
  Completer<void>? backgroundGate;

  /// Whether Android would run `HealthConnectSyncWorker`.
  bool scheduled = false;
  PlatformException? scheduleFailure;

  final calls = <String>[];
  DateTime? readFrom;

  int count(String method) => calls.where((call) => call == method).length;

  Future<Object?> _answer(MethodCall call) async {
    calls.add(call.method);
    if (call.method == 'availability') return availability;
    if (call.method == 'install') return true;
    if (call.method == 'cancelSync') return scheduled = false;
    if (failure case final failure?) throw failure;
    switch (call.method) {
      case 'background':
        final answer = background;
        await backgroundGate?.future;
        return answer;
      case 'requestBackground':
        return background = backgroundAnswer;
      case 'scheduleSync':
        if (scheduleFailure case final failure?) throw failure;
        return scheduled = true;
      case 'openSettings':
        return true;
      case 'requestPermissions':
        await gate?.future;
        granted = {...granted, ...willGrant};
        return granted.toList();
      case 'granted':
        return granted.toList();
      case 'readDays':
        if (readFailure case final failure?) throw failure;
        final observed = (now ?? DateTime.now()).toUtc();
        final from = DateTime.fromMillisecondsSinceEpoch(
          (call.arguments as Map)['start'] as int,
          isUtc: true,
        );
        readFrom = from;
        await gate?.future;
        final last = observed.difference(from).inDays;
        return {
          'observed': observed.millisecondsSinceEpoch,
          'granted': granted.toList(),
          'days': [
            for (var day = 0; day <= last; day++)
              if ([
                steps,
                minutes,
                distance,
                calories,
              ].any((values) => values.containsKey(last - day)))
                {
                  'start': from.add(Duration(days: day)).millisecondsSinceEpoch,
                  'steps': granted.contains('steps') ? steps[last - day] : null,
                  'active_minutes': granted.contains('activity')
                      ? minutes[last - day]
                      : null,
                  'distance_meters': granted.contains('distance')
                      ? distance[last - day]
                      : null,
                  'active_calories_kcal': granted.contains('calories')
                      ? calories[last - day]
                      : null,
                },
          ],
        };
    }
    throw MissingPluginException();
  }
}
