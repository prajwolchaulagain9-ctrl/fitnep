import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart' show AuthorizationFailure;
import '../../model/client/step_history.dart';
import '../authorization/authorization_repository.dart';

final stepHistoryRepositoryProvider = Provider<StepHistoryRepository>(
  (ref) => StepHistoryRepository(ref.watch(authorizationRepositoryProvider)),
);

/// The signed-in client's saved daily steps, with their normal session. A
/// client who has not accepted the current privacy policy can only delete, with
/// `StepHistoryDeletionService`.
class StepHistoryRepository {
  const StepHistoryRepository(this._api);

  final AuthorizationRepository _api;

  String _path(String clientId) =>
      'clients/${Uri.encodeComponent(clientId)}/activity-days';

  /// Both dates are Nepal calendar dates and included.
  Future<StepHistory> load(
    String clientId, {
    required DateTime from,
    required DateTime to,
  }) async {
    final days = to.difference(from).inDays + 1;
    if (days < 1 || days > maxStepHistoryDays) {
      throw ArgumentError('Choose 1 to $maxStepHistoryDays days.');
    }
    return StepHistory.fromJson(
      await _api.request(
        _path(clientId),
        query: {'from': stepHistoryDate(from), 'to': stepHistoryDate(to)},
      ),
      from: from,
      to: to,
    );
  }

  /// Saves whole-day totals of this installation. Completes only when the server
  /// answered for every day; sending the same totals again is safe. It may keep
  /// a higher total of another phone or refuse a day the client deleted.
  Future<void> upload(
    String clientId,
    String installationId,
    List<StepDayReading> days,
  ) async {
    if (days.isEmpty || days.length > maxStepUploadDays) {
      throw ArgumentError('Send 1 to $maxStepUploadDays days.');
    }
    final result = await _api.request(
      _path(clientId),
      method: 'PUT',
      data: {
        'installation_id': installationId,
        'days': [
          for (final day in days)
            {
              'date': day.date,
              'steps': day.steps,
              'observed_at': day.observedAt.toUtc().toIso8601String(),
            },
        ],
      },
    );
    if (result['days'] case final List<Object?> saved
        when saved.length == days.length) {
      return;
    }
    throw const FormatException('Invalid step upload answer.');
  }

  /// Deletes every saved day for good. Completes only when the server confirms
  /// it; repeating it is safe.
  Future<void> deleteAll(String clientId) async {
    try {
      final result = await _api.request(_path(clientId), method: 'DELETE');
      if (result['deleted'] == true) return;
    } on AuthorizationRequestFailure catch (failure) {
      throw StepHistoryDeletionFailure.fromStatus(failure.statusCode);
    } on AuthorizationFailure {
      // Reported below.
    } on FormatException {
      // Reported below.
    }
    throw const StepHistoryDeletionFailure(
      StepHistoryDeletionProblem.unconfirmed,
    );
  }
}
