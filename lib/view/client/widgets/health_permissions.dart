import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/client_health_data.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// Says which of steps and activity Health Connect does not let FitNep read.
/// Null when both are allowed.
String? missingHealthDataText(Set<HealthPermission> allowed) => switch ((
  allowed.contains(HealthPermission.steps),
  allowed.contains(HealthPermission.activity),
)) {
  (true, true) => null,
  (false, true) => 'Steps are not allowed in Health Connect.',
  (true, false) => 'Activity is not allowed in Health Connect.',
  (false, false) => 'Steps and activity are not allowed in Health Connect.',
};

/// Opens the page that lists every permission and can ask for missing ones.
void reviewHealthPermissions(BuildContext context) =>
    unawaited(context.push(AppRoutes.clientHealthPermissionRequest));

/// Runs [open], which leaves the app, and says so when it cannot.
Future<void> openHealthConnect(
  BuildContext context,
  Future<bool> Function() open,
) async {
  if (await open() || !context.mounted) return;
  ScaffoldMessenger.of(context)
      .showMessage('Could not open Health Connect.', tone: FitTone.warning);
}
