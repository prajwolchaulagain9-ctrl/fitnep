import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/app_config.dart';
import '../../authentication/data/registration_privacy.dart';
import '../../authentication/providers/authentication_controller.dart';
import '../../authentication/providers/hosted_session_ready.dart';
import '../../account/providers/account_session.dart';
import '../providers/offline_published_plan.dart';
import '../../shared/screens/client_records_page.dart';
import '../../routes/route_access_gate.dart';
import 'client_bottom_navigation.dart';
import 'saved_plan_fallback.dart';

class ClientPlanAccess extends ConsumerWidget {
  const ClientPlanAccess({super.key, this.initialCategory});

  final String? initialCategory;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClientOfflineAccess(
    child: RouteAccessGate(
      requiredPermission: 'view_own_client_records',
      builder: (_) {
        final id = ref.read(routeSessionProvider).requireValue!.uid;
        return ClientTabScaffold(
          current: ClientTab.plan,
          child: ClientRecordsPage(
            clientId: id,
            initialCategory: initialCategory,
          ),
        );
      },
    ),
  );
}

class ClientOfflineAccess extends ConsumerWidget {
  const ClientOfflineAccess({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider);
    final viewer = session.asData?.value;
    final uid = viewer?.uid;
    Object? failure = session.asError?.error;
    if (uid != null &&
        viewer?.role == FitNepRole.client &&
        !AppConfig.useFirebaseEmulators) {
      final privacy = ref.watch(registrationAcceptedProvider(uid));
      failure = privacy.asError?.error;
      if (privacy.asData?.value == true && AppConfig.hostedSessionsEnabled) {
        failure = ref.watch(hostedSessionReadyProvider(uid)).asError?.error;
      }
    }

    if (!canShowSavedPlan(failure)) return child;
    return SavedPlanFallback(
      child: child,
      onReconnect: () {
        final owner = uid ?? ref.read(authenticationStateProvider).value?.uid;
        if (owner != null) {
          ref.invalidate(registrationAcceptedProvider(owner));
          ref.invalidate(hostedSessionReadyProvider(owner));
        }
        ref.invalidate(accountSessionProvider);
        ref.invalidate(routeSessionProvider);
      },
    );
  }
}
