import 'package:fitnep/model/client/client_meal_record.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final updatedAt = DateTime.utc(2026, 12, 17, 3, 20);

  ClientMealRecord build({
    MealTrackingState trackingState = MealTrackingState.logged,
    MealAdherenceStatus? adherenceStatus = MealAdherenceStatus.followed,
    String? note,
    String? photoUrl,
    DateTime? loggedAt,
    String mealId = 'meal-0',
    String localDate = '2026-12-17',
  }) => ClientMealRecord(
    clientId: 'client-1',
    planId: 'plan-1',
    planVersion: 2,
    mealId: mealId,
    mealName: 'Breakfast',
    trackingState: trackingState,
    adherenceStatus: adherenceStatus,
    note: note,
    photoUrl: photoUrl,
    localDate: localDate,
    timezone: nepalTimezone,
    loggedAt:
        loggedAt ??
        (trackingState == MealTrackingState.logged ? loggedAtValue : null),
    updatedAt: updatedAt,
  );

  test("Given every adherence status, when a meal record is serialized and deserialized, then the status is preserved", () {
    for (final adherence in MealAdherenceStatus.values) {
      final record = build(
        adherenceStatus: adherence,
        note: adherence == MealAdherenceStatus.partlyFollowed
            ? '  Ate half the rice.  '
            : null,
        photoUrl: adherence == MealAdherenceStatus.replaced
            ? 'https://example.com/meal.jpg'
            : null,
      );
      final json = record.toJson();
      expect(json['tracking_state'], 'logged');
      expect(json['adherence_status'], adherence.apiValue);
      expect(json['local_date'], '2026-12-17');
      expect(json['timezone'], 'Asia/Kathmandu');
      expect(json['client_id'], 'client-1');
      expect(json['plan_id'], 'plan-1');
      expect(json['plan_version'], 2);
      expect(json['meal_id'], 'meal-0');
      expect(json['meal_name'], 'Breakfast');
      expect(ClientMealRecord.fromJson(json), record);
    }
  });

  test("Given a meal record with a note and photo, when they are serialized, then both are optional and trimmed", () {
    final plain = build();
    expect(plain.note, isNull);
    expect(plain.photoUrl, isNull);
    expect(plain.toJson().containsKey('note'), isFalse);
    expect(plain.toJson().containsKey('photo_url'), isFalse);

    final withNote = build(note: '  Less oil  ');
    expect(withNote.note, 'Less oil');
    expect(withNote.toJson()['note'], 'Less oil');

    final blankNote = build(note: '   ');
    expect(blankNote.note, isNull);

    final fromServer = ClientMealRecord.fromJson({
      ...plain.toJson(),
      'note': null,
      'photo_url': null,
    });
    expect(fromServer.note, isNull);
    expect(fromServer.photoUrl, isNull);
  });

  test("Given a skipped meal, when it is recorded, then it is a completed logged report, not pending", () {
    final skipped = build(adherenceStatus: MealAdherenceStatus.skipped);
    expect(skipped.trackingState, MealTrackingState.logged);
    expect(skipped.isLogged, isTrue);
    expect(skipped.isPending, isFalse);
    expect(skipped.adherenceStatus, MealAdherenceStatus.skipped);
    expect(ClientMealRecord.fromJson(skipped.toJson()), skipped);
  });

  test("Given a pending meal with a photo, when adherence is checked, then the photo does not make the meal logged", () {
    final pending = build(
      trackingState: MealTrackingState.pending,
      adherenceStatus: null,
      photoUrl: 'https://example.com/meal.jpg',
      loggedAt: null,
    );
    expect(pending.isPending, isTrue);
    expect(pending.isLogged, isFalse);
    expect(pending.photoUrl, 'https://example.com/meal.jpg');
    final json = pending.toJson();
    expect(json['tracking_state'], 'pending');
    expect(json.containsKey('adherence_status'), isFalse);
    expect(json.containsKey('logged_at'), isFalse);
    expect(ClientMealRecord.fromJson(json), pending);
  });

  test("Given invalid record values, when a meal record is created, then the values are rejected", () {
    expect(() => build(adherenceStatus: null), throwsFormatException);
    expect(
      () => build(
        trackingState: MealTrackingState.pending,
        adherenceStatus: MealAdherenceStatus.followed,
        loggedAt: null,
      ),
      throwsFormatException,
    );
    expect(() => build(localDate: '2026-02-30'), throwsFormatException);
    expect(
      () => build(photoUrl: 'ftp://example.com/meal.jpg'),
      throwsFormatException,
    );
    expect(
      () => build(note: 'a' * (maxMealNoteLength + 1)),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord(
        clientId: '',
        planId: 'plan-1',
        planVersion: 1,
        mealId: 'meal-0',
        mealName: 'Breakfast',
        trackingState: MealTrackingState.pending,
        localDate: '2026-12-17',
        timezone: nepalTimezone,
        updatedAt: updatedAt,
      ),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord(
        clientId: 'client-1',
        planId: 'plan-1',
        planVersion: 0,
        mealId: 'meal-0',
        mealName: 'Breakfast',
        trackingState: MealTrackingState.pending,
        localDate: '2026-12-17',
        timezone: nepalTimezone,
        updatedAt: updatedAt,
      ),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord.fromJson({'tracking_state': 'logged'}),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord.fromJson({
        ...build().toJson(),
        'tracking_state': 'done',
      }),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord.fromJson({
        ...build().toJson(),
        'adherence_status': 'unknown',
      }),
      throwsFormatException,
    );
    expect(
      () => ClientMealRecord.fromJson({
        ...build().toJson(),
        'updated_at': 'not-a-date',
      }),
      throwsFormatException,
    );
  });

  test("Given a legacy status map, when it is parsed, then it converts to a record", () {
    final logged = ClientMealRecord.fromLegacyStatus(
      clientId: 'client-1',
      planId: 'plan-1',
      planVersion: 1,
      mealId: 'meal-0',
      mealName: 'Breakfast',
      status: 'logged',
      localDate: '2026-12-17',
    );
    expect(logged.trackingState, MealTrackingState.logged);
    expect(logged.adherenceStatus, MealAdherenceStatus.followed);
    expect(logged.localDate, '2026-12-17');

    final skipped = ClientMealRecord.fromLegacyStatus(
      clientId: 'client-1',
      planId: 'plan-1',
      planVersion: 1,
      mealId: 'meal-0',
      mealName: 'Breakfast',
      status: 'skipped',
      localDate: '2026-12-17',
    );
    expect(skipped.adherenceStatus, MealAdherenceStatus.skipped);
    final newStatus = ClientMealStatus.readSaved('partly_followed');
    expect(newStatus, ClientMealStatus.logged);
  });

  test(
    "Given a daily meal response, when it is parsed, then detailed records are read and missing records fall back to statuses",
    () {
      final day = (
        planId: 'plan-1',
        version: 2,
        date: '2026-12-17',
        meals: <ClientMeal>[
          (
            key: 'meal-0',
            reminderKey: null,
            name: 'Breakfast',
            time: '07:30',
            foods: [],
          ),
          (
            key: 'meal-1',
            reminderKey: null,
            name: 'Lunch',
            time: null,
            foods: [],
          ),
        ],
        statuses: {
          'meal-0': ClientMealStatus.logged,
          'meal-1': ClientMealStatus.skipped,
        },
        records: const <String, ClientMealRecord>{},
      );
      final detailed = build(
        adherenceStatus: MealAdherenceStatus.partlyFollowed,
      );
      final records = clientMealRecordsFromJson(
        {
          'statuses': {'meal-0': 'logged', 'meal-1': 'skipped'},
          'records': {'meal-0': detailed.toJson()},
        },
        clientId: 'client-1',
        day: day,
      );
      expect(records['meal-0'], detailed);
      expect(records['meal-1']?.adherenceStatus, MealAdherenceStatus.skipped);
      expect(records['meal-1']?.trackingState, MealTrackingState.logged);
    },
  );

  test("Given two meal records for the same meal occurrence, when identity is checked, then they match", () {
    final first = build();
    final same = build(note: 'different note');
    final otherDay = build(localDate: '2026-12-18');
    expect(first.sameOccurrenceAs(same), isTrue);
    expect(first.identity, same.identity);
    expect(first.sameOccurrenceAs(otherDay), isFalse);
  });
}

final loggedAtValue = DateTime.utc(2026, 12, 17, 3, 15);
