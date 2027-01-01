import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../client/models/published_diet_plan.dart';
import '../../shared/app_config.dart';
import '../../authentication/models/privacy_policy.dart';

typedef SavedPublishedDietPlan = ({
  PublishedDietPlan plan,
  Map<String, dynamic> data,
  DateTime savedAt,
  String? sessionId,
});

final publishedDietPlanCacheProvider = Provider<PublishedDietPlanCache>(
  (ref) => PublishedDietPlanCache(),
);

class PublishedDietPlanCache {
  PublishedDietPlanCache() : _prefs = SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;
  final _latestResult = <String, int>{};
  final _cleared = <String>{};
  int _loadSequence = 0;
  Future<void> _writes = Future.value();

  static const _planFields = {
    'id',
    'status',
    'title',
    'description',
    'version',
    'published_at',
    'created_at',
    'days',
    'food_items',
    'foods',
    'meal_days',
  };

  String _key(String uid) =>
      'fitnep_published_plan_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  int beginLoad() => ++_loadSequence;

  /// A newer authoritative result or a clear supersedes an unfinished refresh.
  Future<void> finishLoad(
    String uid,
    int load,
    Map<String, dynamic>? plan, {
    String? sessionId,
  }) {
    if (load <= (_latestResult[uid] ?? 0)) return Future.value();
    if (plan == null) return clear(uid);
    _latestResult[uid] = load;
    return _write(() async {
      if (_latestResult[uid] != load) return;
      final prefs = await _prefs;
      await prefs.setString(
        _key(uid),
        jsonEncode({
          'uid': uid,
          'saved_at': DateTime.now().toUtc().toIso8601String(),
          'session_id': ?sessionId,
          'privacy_version': privacyPolicyVersion,
          'plan': {
            for (final key in _planFields)
              if (plan.containsKey(key)) key: plan[key],
          },
        }),
      );
      if (_latestResult[uid] == load) _cleared.remove(uid);
    });
  }

  Future<void> clear(String uid) {
    _latestResult[uid] = ++_loadSequence;
    _cleared.add(uid);
    return _write(() async {
      final prefs = await _prefs;
      await prefs.remove(_key(uid));
    });
  }

  Future<SavedPublishedDietPlan?> read(String uid) async {
    await _writes;
    if (_cleared.contains(uid)) return null;
    final result = _latestResult[uid];
    try {
      final prefs = await _prefs;
      final stored = prefs.getString(_key(uid));
      if (stored == null || _latestResult[uid] != result) return null;
      final envelope = jsonDecode(stored);
      if (envelope
          case {
            'uid': final String owner,
            'saved_at': final String timestamp,
            'plan': final Map<String, dynamic> row,
          }
          when owner == uid) {
        final savedAt = DateTime.tryParse(timestamp);
        final plan = PublishedDietPlan.fromJson(row);
        if (savedAt != null && plan != null) {
          return (
            plan: plan,
            data: row,
            savedAt: savedAt,
            sessionId:
                envelope['privacy_version'] == privacyPolicyVersion &&
                    envelope['session_id'] is String
                ? envelope['session_id'] as String
                : null,
          );
        }
      }
    } catch (_) {
      // A damaged entry or an unavailable store delivers no saved copy.
    }
    return null;
  }

  Future<void> _write(Future<void> Function() update) =>
      _writes = _writes.then((_) async {
        try {
          await update();
        } catch (_) {
          // Storage failures must not stop online reads or signing out.
        }
      });
}
