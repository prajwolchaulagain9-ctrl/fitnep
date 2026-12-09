import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/firebase_providers.dart';

const mealReminderLeadTimes = [5, 10, 15, 30, 60];

typedef ReminderPreferences = ({
  bool mealEnabled,
  bool weightEnabled,
  int mealMinutesBefore,
  bool isSaving,
});

final reminderPreferencesRepositoryProvider =
    Provider<ReminderPreferencesRepository>(
      (ref) => ReminderPreferencesRepository(ref.watch(firestoreProvider)),
    );

final reminderPreferencesProvider = StreamProvider.autoDispose
    .family<ReminderPreferences, String>(
      (ref, uid) => ref.watch(reminderPreferencesRepositoryProvider).watch(uid),
      retry: (_, _) => null,
    );

class ReminderPreferencesRepository {
  const ReminderPreferencesRepository(this._firestore);

  static const _mealEnabled = 'meal_reminders_enabled';
  static const _weightEnabled = 'weight_reminders_enabled';
  static const _mealMinutesBefore = 'meal_reminder_minutes_before';

  final FirebaseFirestore _firestore;

  DocumentReference<Map<String, dynamic>> _document(String uid) =>
      _firestore.doc('users/$uid/preferences/notifications');

  Stream<ReminderPreferences> watch(String uid) =>
      _document(uid).snapshots(includeMetadataChanges: true).map((snapshot) {
        final fields = snapshot.data();
        final minutes = fields?[_mealMinutesBefore];
        return (
          mealEnabled: fields?[_mealEnabled] == true,
          weightEnabled: fields?[_weightEnabled] == true,
          mealMinutesBefore:
              minutes is int && mealReminderLeadTimes.contains(minutes)
              ? minutes
              : 15,
          isSaving: snapshot.metadata.hasPendingWrites,
        );
      });

  Future<void> save(
    String uid, {
    bool? mealEnabled,
    bool? weightEnabled,
    int? mealMinutesBefore,
  }) => _document(uid).set({
    _mealEnabled: ?mealEnabled,
    _weightEnabled: ?weightEnabled,
    _mealMinutesBefore: ?mealMinutesBefore,
  }, SetOptions(merge: true));
}
