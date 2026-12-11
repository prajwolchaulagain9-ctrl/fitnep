import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/nutrition/exchange_list.dart';
import '../../repo/nutrition/exchange_list_repository.dart';

/// Which exchange lists are shown: active or archived, optionally of one food
/// group (filtered by the server).
typedef ExchangeListFilter = ({
  ExchangeListStatus status,
  ExchangeFoodGroup? group,
});

/// The dietitian's own exchange lists for one filter. Released when no screen
/// watches it; screens invalidate it after every change.
final exchangeListsProvider = FutureProvider.autoDispose
    .family<ExchangeListCollection, ExchangeListFilter>(
      (ref, filter) => ref
          .watch(exchangeListRepositoryProvider)
          .list(status: filter.status, foodGroup: filter.group),
    );
