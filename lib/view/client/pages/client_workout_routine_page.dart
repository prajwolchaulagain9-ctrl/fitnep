import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/top_back_button.dart';

/// Workout routines need approval from the client's dietitian or authorised
/// staff. FitNep has no approval workflow yet, so the routine stays locked
/// for every client and this page explains how to ask for access.
class ClientWorkoutRoutinePage extends StatelessWidget {
  const ClientWorkoutRoutinePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Workout Routine'),
        actions: const [TopBackButton()],
      ),
      body: SafeArea(
        top: false,
        child: FitEmptyState(
          key: const Key('workout_routine_locked'),
          icon: Icons.lock_outline_rounded,
          title: 'Your workout routine is locked',
          message:
              'Your dietitian prepares a workout routine for you. To ask for '
              'access, speak to your care team, for example at your '
              'consultation. Your routine appears here once your dietitian '
              'or an authorised staff member approves it.',
          action: OutlinedButton.icon(
            key: const Key('workout_routine_consultations'),
            onPressed: () => context.go(AppRoutes.clientConsultations),
            icon: const Icon(Icons.event_note_outlined),
            label: const Text('View consultations'),
          ),
        ),
      ),
    );
  }
}
