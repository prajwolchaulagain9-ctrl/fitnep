const maxMealNoteLength = 500;
const maxMealPhotoUrlLength = 2000;
const nepalTimezone = 'Asia/Kathmandu';

/// Whether the client has reported the meal yet.
enum MealTrackingState {
  pending('pending', 'Pending'),
  logged('logged', 'Logged');

  const MealTrackingState(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static MealTrackingState readSaved(Object? value) => switch (value) {
    'pending' => pending,
    'logged' => logged,
    _ => throw const FormatException('Invalid meal tracking state.'),
  };
}

/// How closely the client followed the planned meal. A skipped meal is a
/// completed report, so it is an adherence status and not a pending state.
enum MealAdherenceStatus {
  followed('followed', 'Followed'),
  partlyFollowed('partly_followed', 'Partly Followed'),
  replaced('replaced', 'Replaced'),
  skipped('skipped', 'Skipped');

  const MealAdherenceStatus(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static MealAdherenceStatus readSaved(Object? value) => switch (value) {
    'followed' => followed,
    'partly_followed' => partlyFollowed,
    'replaced' => replaced,
    'skipped' => skipped,
    _ => throw const FormatException('Invalid meal adherence status.'),
  };
}

/// One meal occurrence for a client, a plan version and a Nepal calendar day.
///
/// A note and a photo are optional. A photo never marks a meal as logged by
/// itself; only [trackingState] says whether the meal is pending or logged.
class ClientMealRecord {
  const ClientMealRecord._({
    required this.clientId,
    required this.planId,
    required this.planVersion,
    required this.mealId,
    required this.mealName,
    required this.trackingState,
    required this.adherenceStatus,
    required this.note,
    required this.photoUrl,
    required this.localDate,
    required this.timezone,
    required this.loggedAt,
    required this.updatedAt,
  });

  factory ClientMealRecord({
    required String clientId,
    required String planId,
    required int planVersion,
    required String mealId,
    required String mealName,
    required MealTrackingState trackingState,
    MealAdherenceStatus? adherenceStatus,
    String? note,
    String? photoUrl,
    required String localDate,
    required String timezone,
    DateTime? loggedAt,
    required DateTime updatedAt,
  }) {
    if (clientId.trim().isEmpty ||
        planId.trim().isEmpty ||
        mealId.trim().isEmpty ||
        mealName.trim().isEmpty) {
      throw const FormatException('Invalid meal record identity.');
    }
    if (planVersion < 1) {
      throw const FormatException('Invalid meal plan version.');
    }
    if (!_isCalendarDate(localDate)) {
      throw const FormatException('Invalid meal local date.');
    }
    if (timezone.trim().isEmpty) {
      throw const FormatException('Invalid meal timezone.');
    }
    switch (trackingState) {
      case MealTrackingState.pending:
        if (adherenceStatus != null || loggedAt != null) {
          throw const FormatException(
            'A pending meal cannot have an adherence status or logged time.',
          );
        }
      case MealTrackingState.logged:
        if (adherenceStatus == null || loggedAt == null) {
          throw const FormatException(
            'A logged meal needs an adherence status and logged time.',
          );
        }
    }
    return ClientMealRecord._(
      clientId: clientId,
      planId: planId,
      planVersion: planVersion,
      mealId: mealId,
      mealName: mealName.trim(),
      trackingState: trackingState,
      adherenceStatus: adherenceStatus,
      note: _readNote(note),
      photoUrl: _readPhotoUrl(photoUrl),
      localDate: localDate,
      timezone: timezone.trim(),
      loggedAt: loggedAt?.toUtc(),
      updatedAt: updatedAt.toUtc(),
    );
  }

  factory ClientMealRecord.fromJson(Object? json) {
    if (json
        case {
          'client_id': final String clientId,
          'plan_id': final String planId,
          'plan_version': final int planVersion,
          'meal_id': final String mealId,
          'meal_name': final String mealName,
          'tracking_state': final String rawTrackingState,
          'local_date': final String localDate,
          'timezone': final String timezone,
          'updated_at': final String rawUpdatedAt,
        }) {
      final updatedAt = DateTime.tryParse(rawUpdatedAt);
      if (updatedAt == null) {
        throw const FormatException('Invalid meal updated time.');
      }
      final trackingState = MealTrackingState.readSaved(rawTrackingState);
      final rawAdherence = json['adherence_status'];
      final adherenceStatus = rawAdherence == null
          ? null
          : MealAdherenceStatus.readSaved(rawAdherence);
      final rawLoggedAt = json['logged_at'];
      final loggedAt = rawLoggedAt == null
          ? null
          : DateTime.tryParse(rawLoggedAt is String ? rawLoggedAt : '');
      if (rawLoggedAt != null && loggedAt == null) {
        throw const FormatException('Invalid meal logged time.');
      }
      final rawNote = json['note'];
      if (rawNote != null && rawNote is! String) {
        throw const FormatException('Invalid meal note.');
      }
      final rawPhotoUrl = json['photo_url'];
      if (rawPhotoUrl != null && rawPhotoUrl is! String) {
        throw const FormatException('Invalid meal photo URL.');
      }
      return ClientMealRecord(
        clientId: clientId,
        planId: planId,
        planVersion: planVersion,
        mealId: mealId,
        mealName: mealName,
        trackingState: trackingState,
        adherenceStatus: adherenceStatus,
        note: rawNote as String?,
        photoUrl: rawPhotoUrl as String?,
        localDate: localDate,
        timezone: timezone,
        loggedAt: loggedAt,
        updatedAt: updatedAt,
      );
    }
    throw const FormatException('Invalid meal record.');
  }

  /// Builds a record from the older `statuses` map, which only stored
  /// `logged` or `skipped` for each meal key.
  factory ClientMealRecord.fromLegacyStatus({
    required String clientId,
    required String planId,
    required int planVersion,
    required String mealId,
    required String mealName,
    required String status,
    required String localDate,
  }) {
    final adherence = switch (status) {
      'logged' || 'followed' => MealAdherenceStatus.followed,
      'partly_followed' => MealAdherenceStatus.partlyFollowed,
      'replaced' => MealAdherenceStatus.replaced,
      'skipped' => MealAdherenceStatus.skipped,
      _ => throw const FormatException('Invalid saved meal status.'),
    };
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return ClientMealRecord(
      clientId: clientId,
      planId: planId,
      planVersion: planVersion,
      mealId: mealId,
      mealName: mealName,
      trackingState: MealTrackingState.logged,
      adherenceStatus: adherence,
      localDate: localDate,
      timezone: nepalTimezone,
      loggedAt: epoch,
      updatedAt: epoch,
    );
  }

  final String clientId;
  final String planId;
  final int planVersion;
  final String mealId;
  final String mealName;
  final MealTrackingState trackingState;
  final MealAdherenceStatus? adherenceStatus;
  final String? note;
  final String? photoUrl;
  final String localDate;
  final String timezone;
  final DateTime? loggedAt;
  final DateTime updatedAt;

  bool get isPending => trackingState == MealTrackingState.pending;
  bool get isLogged => trackingState == MealTrackingState.logged;

  /// Identity of the meal occurrence. Two records with the same identity
  /// describe the same meal and must not be stored twice.
  ({String clientId, String planId, int planVersion, String mealId, String localDate})
  get identity => (
    clientId: clientId,
    planId: planId,
    planVersion: planVersion,
    mealId: mealId,
    localDate: localDate,
  );

  bool sameOccurrenceAs(ClientMealRecord other) =>
      clientId == other.clientId &&
      planId == other.planId &&
      planVersion == other.planVersion &&
      mealId == other.mealId &&
      localDate == other.localDate;

  Map<String, Object> toJson() => {
    'client_id': clientId,
    'plan_id': planId,
    'plan_version': planVersion,
    'meal_id': mealId,
    'meal_name': mealName,
    'tracking_state': trackingState.apiValue,
    'adherence_status': ?adherenceStatus?.apiValue,
    'note': ?note,
    'photo_url': ?photoUrl,
    'local_date': localDate,
    'timezone': timezone,
    'logged_at': ?loggedAt?.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is ClientMealRecord &&
      other.clientId == clientId &&
      other.planId == planId &&
      other.planVersion == planVersion &&
      other.mealId == mealId &&
      other.mealName == mealName &&
      other.trackingState == trackingState &&
      other.adherenceStatus == adherenceStatus &&
      other.note == note &&
      other.photoUrl == photoUrl &&
      other.localDate == localDate &&
      other.timezone == timezone &&
      other.loggedAt == loggedAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    clientId,
    planId,
    planVersion,
    mealId,
    mealName,
    trackingState,
    adherenceStatus,
    note,
    photoUrl,
    localDate,
    timezone,
    loggedAt,
    updatedAt,
  );

  static bool _isCalendarDate(String value) {
    if (value.length != 10) return false;
    return DateTime.tryParse('${value}T00:00:00Z')
            ?.toIso8601String()
            .split('T')
            .first ==
        value;
  }

  static String? _readNote(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > maxMealNoteLength) {
      throw const FormatException('Meal note is too long.');
    }
    return trimmed;
  }

  static String? _readPhotoUrl(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > maxMealPhotoUrlLength) {
      throw const FormatException('Meal photo URL is too long.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !(uri.scheme == 'https' || uri.scheme == 'http') ||
        uri.host.isEmpty) {
      throw const FormatException('Invalid meal photo URL.');
    }
    return trimmed;
  }
}
