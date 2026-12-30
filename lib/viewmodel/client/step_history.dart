import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/step_history.dart';
import '../../repo/client/step_history_repository.dart';

/// The clock that decides the current Nepal week; overridden in tests.
final stepHistoryClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Some days of one client. The dates are Nepal calendar dates.
typedef StepHistoryRange = ({String clientId, DateTime from, DateTime to});

final stepHistoryProvider = FutureProvider.autoDispose
    .family<StepHistory, StepHistoryRange>(
      (ref, range) => ref
          .watch(stepHistoryRepositoryProvider)
          .load(range.clientId, from: range.from, to: range.to),
      retry: (_, _) => null,
    );
