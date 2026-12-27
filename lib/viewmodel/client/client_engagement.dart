import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_engagement.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';

/// The clock that tells which Nepal day it is; overridden in tests.
final engagementClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

String _nepalDay(DateTime now) =>
    nepalWallClock(now).toIso8601String().substring(0, 10);

/// Today's Nepal date, `YYYY-MM-DD`, on this phone.
String engagementDay(WidgetRef ref) =>
    _nepalDay(ref.read(engagementClockProvider)());

/// What is remembered between two reads for one client.
class _Remembered {
  /// The last answer, until access is lost or its day is over.
  ClientEngagement? answer;

  /// The Nepal day on which the newest read started.
  String? readOn;
}

final _rememberedProvider = Provider.autoDispose.family<_Remembered, String>(
  (ref, clientId) => _Remembered(),
);

/// The client's own goals, streak and badges, in one audited read. Saving a
/// meal or water invalidates it.
///
/// When a later read fails, the last answer from the same Nepal day is given
/// again, marked as `outdated`. After lost access nothing is.
final clientEngagementProvider = FutureProvider.autoDispose
    .family<ClientEngagement, String>((ref, clientId) async {
      final remembered = ref.watch(_rememberedProvider(clientId));
      final clock = ref.watch(engagementClockProvider);
      final repository = ref.watch(authorizationRepositoryProvider);
      remembered.readOn = _nepalDay(clock());
      final before = remembered.answer;
      try {
        final engagement = ClientEngagement.fromJson(
          await repository.request(
            'clients/${Uri.encodeComponent(clientId)}/engagement',
          ),
        );
        // A newer read may have started; only that one counts.
        if (ref.mounted) remembered.answer = engagement;
        return engagement;
      } catch (error) {
        final last = remembered.answer;
        if (error is AuthorizationRequestFailure && error.isAccessDenied) {
          // A newer read may have been answered since; that one counts.
          if (identical(remembered.answer, before)) remembered.answer = null;
        } else if (last != null && last.today == _nepalDay(clock())) {
          return last.asOutdated();
        }
        rethrow;
      }
    }, retry: (_, _) => null);

/// Reads the goals again for a pull, a return to the app, a new day or Try
/// again. A read that is already on its way today is shared. After a saved
/// change, invalidate [clientEngagementProvider] instead: a read from before
/// the change may miss it.
void refreshClientEngagement(WidgetRef ref, String clientId) {
  final provider = clientEngagementProvider(clientId);
  final loading = ref.read(provider).isLoading;
  if (loading &&
      ref.read(_rememberedProvider(clientId)).readOn == engagementDay(ref)) {
    return;
  }
  ref.invalidate(provider);
}
