import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/dietitian/dietitian_meal_adherence.dart';
import '../../model/shared/nepal_time.dart';
import '../../repo/authorization/authorization_repository.dart';

final dietitianMealAdherenceDateProvider = NotifierProvider.autoDispose
    .family<DietitianMealAdherenceDate, String?, String>(
      DietitianMealAdherenceDate.new,
    );

class DietitianMealAdherenceDate extends Notifier<String?> {
  DietitianMealAdherenceDate(String _);

  @override
  String? build() => null;

  void select(String date) => state = date;
}

/// Keeps dates already loaded during this visit so stepping back and forth
/// does not repeat the authenticated API/Firestore read.
final _dietitianMealAdherenceCacheProvider =
    Provider.autoDispose
        .family<Map<String, DietitianMealAdherenceDay>, String>(
          (ref, clientId) => {},
        );

final dietitianMealAdherenceProvider = FutureProvider.autoDispose
    .family<DietitianMealAdherenceDay, String>((ref, clientId) async {
      final selected = ref.watch(dietitianMealAdherenceDateProvider(clientId));
      final cache = ref.watch(_dietitianMealAdherenceCacheProvider(clientId));
      final requestedDate = selected ?? nepalCalendarDateString();
      final cached = cache[requestedDate];
      if (cached != null) return cached;

      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request(
            AppConstants.dietitianClientMealAdherenceEndpoint(clientId),
            query: selected == null ? null : {'date': selected},
          );
      final day = DietitianMealAdherenceDay.fromJson(
        response,
        clientId: clientId,
      );
      if (selected != null && day.scheduledDate != selected) {
        throw const FormatException('Unexpected meal adherence date.');
      }
      cache[requestedDate] = day;
      cache[day.scheduledDate] = day;
      return day;
    }, retry: (_, _) => null);

/// Invalidates every cached date for one client after a pull-to-refresh.
void refreshDietitianMealAdherence(WidgetRef ref, String clientId) {
  ref.invalidate(_dietitianMealAdherenceCacheProvider(clientId));
  ref.invalidate(dietitianMealAdherenceProvider(clientId));
}

String nepalCalendarDateString([DateTime? instant]) {
  final wall = nepalWallClock(instant ?? DateTime.now());
  String two(int value) => value.toString().padLeft(2, '0');
  return '${wall.year.toString().padLeft(4, '0')}-${two(wall.month)}-${two(wall.day)}';
}
