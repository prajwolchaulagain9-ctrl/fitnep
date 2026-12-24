import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/account.dart';
import '../../repo/authorization/authorization_repository.dart';
import '../../repo/shared/friendly_error.dart';
import '../../repo/staff/admin_shift_repository.dart';
import '../../repo/staff/team_schedule_repository.dart';
import '../authorization/account_session.dart';
import 'team_schedule_controller.dart';

/// The team schedule with the details an admin needs. It loads and moves
/// between weeks exactly like the staff schedule.
class AdminShiftController extends TeamScheduleController {
  @override
  TeamScheduleRepository get repository =>
      ref.read(adminShiftRepositoryProvider);
}

final adminShiftsProvider =
    NotifierProvider.autoDispose<AdminShiftController, TeamScheduleState>(
      AdminShiftController.new,
    );

/// The staff who can be chosen for a shift, read again for every form.
final activeShiftStaffProvider =
    FutureProvider.autoDispose<List<FitNepAccount>>((ref) {
      ref.watch(accountSessionProvider.select((account) => account.value?.id));
      return ref.watch(adminShiftRepositoryProvider).activeStaff();
    });

/// Why a change to a shift was not made: the server's own reason, or that it
/// is not known whether the change arrived.
String shiftChangeError(Object error) => switch (error) {
  AuthorizationRequestFailure(:final statusCode?, :final message)
      when statusCode >= 400 && statusCode < 500 =>
    message,
  AuthorizationRequestFailure() || FormatException() =>
    'FitNep could not confirm this change. Check your connection and try '
        'again; it will not be made twice.',
  _ => friendlyErrorMessage(error, action: 'change this shift'),
};

/// True when the shift on screen is out of date, so changing it again cannot
/// succeed until the schedule is read again.
bool isOutdatedShift(Object error) =>
    error is AuthorizationRequestFailure &&
    const {
      'shift-changed',
      'shift-cancelled',
      'shift-started',
      'shift-not-found',
      'attendance-started',
    }.contains(error.apiCode);

/// True when the server needs the admin's explicit confirmation before the
/// person gets a second shift on the same date.
bool needsSecondShiftConfirmation(Object error) =>
    error is AuthorizationRequestFailure &&
    error.apiCode == 'second-shift-confirmation';
