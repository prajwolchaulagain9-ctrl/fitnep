import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;

/// Water and engagement answers in the shape of the real API, for tests only.
class FakeWaterServer extends Fake implements AuthorizationRepository {
  FakeWaterServer({this.targetMl = 2000, this.targetSource = 'default'});

  int targetMl;
  String targetSource;
  int yesterdayByNowMl = 0;
  int? nextTargetMl;

  /// Today's entries, undone ones left out.
  final entries = <Map<String, dynamic>>[];
  final _byRequest = <String, Map<String, dynamic>>{};

  /// Every request, as "METHOD path".
  final requests = <String>[];
  final bodies = <Map<String, dynamic>>[];

  /// Thrown by the next request; with [failAfterSaving] the change is saved
  /// first, like an answer lost on the way back.
  Object? nextError;
  bool failAfterSaving = false;

  /// Requests wait for it when set.
  Completer<void>? gate;

  Map<String, dynamic>? engagement;

  /// The server's date; another value plays a new day.
  String date = nepalDate();

  static String nepalDate([int days = 0]) =>
      nepalWallClock(DateTime.now().add(Duration(days: days)))
          .toIso8601String()
          .substring(0, 10);

  int get total =>
      entries.fold(0, (sum, entry) => sum + (entry['amount_ml'] as int));

  static AuthorizationRequestFailure failure([
    int? status,
    String? code,
    String message = 'Refused by the server.',
  ]) => AuthorizationRequestFailure(
    message,
    host: 'api.fitnep.test',
    type: status == null
        ? DioExceptionType.connectionError
        : DioExceptionType.badResponse,
    statusCode: status,
    apiCode: code,
  );

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) => answer(path, method, data);

  Future<Map<String, dynamic>> answer(
    String path,
    String method,
    Map<String, dynamic>? data,
  ) async {
    requests.add('$method $path');
    if (data != null) bodies.add(data);
    await gate?.future;
    final error = nextError;
    if (error != null && !failAfterSaving) {
      nextError = null;
      throw error;
    }
    final result = _answer(path, method, data);
    if (error != null) {
      nextError = null;
      throw error;
    }
    return result;
  }

  Map<String, dynamic> _answer(
    String path,
    String method,
    Map<String, dynamic>? data,
  ) {
    if (path.endsWith('/engagement')) {
      return engagement ?? engagementJson(waterMl: total, targetMl: targetMl);
    }
    if (path.endsWith('/undo')) {
      if (entries.lastOrNull?['id'] != data!['entry_id']) {
        throw failure(
          409,
          'not-latest',
          'Only the latest entry can be undone.',
        );
      }
      entries.removeLast();
      return _summary;
    }
    if (method == 'POST') {
      final entry = _byRequest.putIfAbsent(data!['request_id'] as String, () {
        final added = {
          'id': 'entry-${_byRequest.length}',
          'amount_ml': data['amount_ml'],
          'recorded_at': DateTime.now().toUtc().toIso8601String(),
        };
        entries.add(added);
        return added;
      });
      return {..._summary, 'entry': entry};
    }
    return {
      ..._summary,
      'entries': [...entries],
      'next_target': nextTargetMl == null
          ? null
          : {'target_ml': nextTargetMl, 'effective_from': nepalDate(1)},
      'yesterday': {'date': nepalDate(-1), 'total_by_now_ml': yesterdayByNowMl},
      'week': [
        for (var day = -6; day < 0; day++)
          {
            'date': nepalDate(day),
            'total_ml': day == -1 ? 1500 : 0,
            'target_ml': day == -1 ? 2000 : null,
          },
        {'date': date, 'total_ml': total, 'target_ml': targetMl},
      ],
    };
  }

  Map<String, dynamic> get _summary => {
    'date': date,
    'total_ml': total,
    'target_ml': targetMl,
    'target_source': targetSource,
    'latest_entry_id': entries.lastOrNull?['id'],
  };
}

/// An engagement answer. [earned] maps badge IDs to the date they were earned.
Map<String, dynamic> engagementJson({
  int planned = 0,
  int recorded = 0,
  int waterMl = 0,
  int targetMl = 2000,
  String targetSource = 'default',
  int percent = 0,
  int streak = 0,
  List<bool> tracked = const [false, false, false, false, false, false, false],
  Map<String, String> earned = const {},
}) => {
  'today': FakeWaterServer.nepalDate(),
  'goals': {
    'meals': {'active': planned > 0, 'planned': planned, 'recorded': recorded},
    'water': {
      'active': true,
      'total_ml': waterMl,
      'target_ml': targetMl,
      'target_source': targetSource,
    },
    'workout': {'active': false, 'status': 'not_assigned'},
    'overall_percent': percent,
  },
  'streak': {
    'current_days': streak,
    'days': [
      for (var day = 0; day < 7; day++)
        {
          'date': FakeWaterServer.nepalDate(day - 6),
          'today': day == 6,
          'tracked': tracked[day],
        },
    ],
  },
  'badges': [
    for (final id in const [
      'hydration_hero',
      'meal_champion',
      'consistency_star',
      'comeback_champion',
      'workout_warrior',
    ])
      {
        'id': id,
        'available': id != 'workout_warrior',
        'earned': earned.containsKey(id),
        'earned_on': earned[id],
      },
  ],
};
