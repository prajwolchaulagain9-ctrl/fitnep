import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'authorization_refresh.dart';
import '../authentication/authentication_controller.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/authorization/published_diet_plan_cache.dart';
import '../../model/authorization/account.dart';
import '../../model/authorization/role_permissions.dart';

// Firebase Auth supplies identity; only live, server-owned accounts supply roles.
final accountSessionProvider = StreamProvider<FitNepAccount?>((ref) async* {
  await ref.watch(authenticationSettledProvider.future);
  final identity = await ref.watch(authenticationStateProvider.future);
  if (identity == null) {
    yield null;
    return;
  }
  final repository = ref.watch(authorizationRepositoryProvider);
  final planCache = ref.read(publishedDietPlanCacheProvider);

  void clearForDeniedRequest(Object error) {
    if (error is AuthorizationRequestFailure && error.isAccessDenied) {
      unawaited(planCache.clear(identity.uid));
    }
  }

  void clearIfClientAccessEnded(FitNepAccount? account) {
    if (account?.id != identity.uid ||
        account?.role != FitNepRole.client ||
        account?.isActive != true) {
      unawaited(planCache.clear(identity.uid));
    }
  }

  final FitNepAccount initial;
  try {
    initial = await repository.current();
  } catch (error) {
    if (ref.mounted) clearForDeniedRequest(error);
    rethrow;
  }
  if (!ref.mounted) return;
  clearIfClientAccessEnded(initial);
  FitNepAccount? published = initial;
  final updates = StreamController<FitNepAccount?>();
  bool ended = false;
  bool hadError = false;
  void publish(FitNepAccount? account) {
    if (ended) return;
    clearIfClientAccessEnded(account);
    // A denied record request must refresh authority without recreating the same
    // screen and retrying that request indefinitely when the role is unchanged.
    final changed =
        hadError ||
        published?.roleRevision != account?.roleRevision ||
        published?.id != account?.id ||
        published?.role != account?.role ||
        published?.auditRead != account?.auditRead ||
        published?.paymentsVerify != account?.paymentsVerify ||
        published?.plansReview != account?.plansReview ||
        published?.isActive != account?.isActive ||
        (published == null) != (account == null);
    published = account;
    hadError = false;
    if (changed) {
      ref.read(authorizationEpochProvider.notifier).refresh();
      updates.add(account);
    }
  }

  void reportFailure(Object error, StackTrace trace) {
    if (ended) return;
    clearForDeniedRequest(error);
    hadError = true;
    updates.addError(error, trace);
  }

  final subscription = repository
      .watchAccount(identity.uid)
      .listen(publish, onError: reportFailure);
  ref.listen(authorizationRefreshProvider, (_, _) async {
    try {
      publish(await repository.current());
    } catch (error, trace) {
      reportFailure(error, trace);
    }
  });
  ref.onDispose(() {
    ended = true;
    unawaited(subscription.cancel());
    unawaited(updates.close());
  });
  yield initial;
  yield* updates.stream;
}, retry: (retryCount, error) => null);
