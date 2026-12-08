import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/shared/app_config.dart';
import '../../../repo/authentication/registration_privacy.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../viewmodel/authentication/hosted_session_ready.dart';
import '../../../viewmodel/authorization/account_session.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../authorization/pages/client_records_page.dart';
import '../../routes/route_access_gate.dart';
import 'client_bottom_navigation.dart';
import 'saved_plan_fallback.dart';

class ClientPlanAccess extends ConsumerWidget {
  const ClientPlanAccess({super.key, this.initialCategory});

  final String? initialCategory;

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

    final gate = RouteAccessGate(
      requiredPermission: 'view_own_client_records',
      builder: (_) {
        final id = ref.read(routeSessionProvider).requireValue!.uid;
        return ClientTabScaffold(
          current: ClientTab.plan,
          child: ClientRecordsPage(
            clientId: id,
            initialCategory: initialCategory,
            hostedSessionId: AppConfig.hostedSessionsEnabled
                ? ref.read(hostedSessionReadyProvider(id)).value
                : null,
          ),
        );
      },
    );
    if (!canShowSavedPlan(failure)) return gate;
    return SavedPlanFallback(
      child: gate,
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
