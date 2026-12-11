import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/notifications/weight_reminder_schedule.dart';
import '../shared/firebase_providers.dart';
import '../authorization/authorization_repository.dart';

export '../../model/notifications/weight_reminder_schedule.dart'
    show WeightReminderSchedule;

const mealReminderLeadTimes = [5, 10, 15, 30, 60];

typedef ReminderPreferences = ({
  bool mealEnabled,
  bool weightEnabled,
  int mealMinutesBefore,
  int mealRevision,
  WeightReminderSchedule? weightSchedule,
  DateTime? weightCompletedPeriod,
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
      _document(uid).snapshots(includeMetadataChanges: true).map(_read);

  Future<ReminderPreferences> readFromServer(String uid) async =>
      _read(await _document(uid).get(const GetOptions(source: Source.server)));

  ReminderPreferences _read(DocumentSnapshot<Map<String, dynamic>> snapshot) {
    final fields = snapshot.data();
    final minutes = fields?[_mealMinutesBefore];
    final mealRevision = fields?['meal_reminder_revision'];
    final schedule = switch (fields?['weight_reminder_schedule']) {
      {'every_days': final int everyDays, 'first_due_at': final Timestamp due}
          when everyDays >= 1 && everyDays <= 365 =>
        (everyDays: everyDays, firstDueAt: due.toDate().toUtc()),
      _ => null,
    };
    final completed = fields?['weight_reminder_completed_period'];
    return (
      mealEnabled: fields?[_mealEnabled] == true,
      weightEnabled: fields?[_weightEnabled] == true,
      mealMinutesBefore:
          minutes is int && mealReminderLeadTimes.contains(minutes)
          ? minutes
          : 15,
      mealRevision: mealRevision is int ? mealRevision : 0,
      weightSchedule: schedule,
      weightCompletedPeriod: completed is Timestamp
          ? completed.toDate().toUtc()
          : null,
      isSaving: snapshot.metadata.hasPendingWrites,
    );
  }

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

Future<void> saveWeightReminderSchedule(
  AuthorizationRepository repository,
  String uid,
  WeightReminderSchedule schedule,
) async {
  final result = await repository.request(
    'clients/${Uri.encodeComponent(uid)}/weight-reminder-schedule',
    method: 'PUT',
    data: {
      'every_days': schedule.everyDays,
      'first_due_at': schedule.firstDueAt.toUtc().toIso8601String(),
    },
  );
  if (result['saved'] != true) {
    throw const FormatException('Weight schedule not saved.');
  }
}
