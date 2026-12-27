import 'package:flutter/material.dart';

import '../../model/admin/client_entity.dart' as admin;
import '../../model/authorization/assigned_client.dart';
import '../../model/client/client_engagement.dart';
import '../../model/client/client_meal_record.dart';
import '../../model/consultations/consultation.dart';
import '../../model/health_assessment/client_intake.dart';
import '../../model/nutrition/exchange_list.dart';
import '../../model/nutrition/library_meal.dart';
import '../../model/packages/package_models.dart';
import '../../model/packages/payment_models.dart' as packages;
import '../../model/staff/admin_attendance.dart';
import '../../model/staff/staff_attendance.dart';
import '../../model/support_chat/support_chat_escalation_status.dart';
import '../../widgets/ui/fitnep_ui.dart';

/// One place that decides how each FitNEP status looks, so the same status
/// has the same tone on every screen. Labels always stay visible: tone only
/// adds emphasis and never carries the meaning on its own.
///
/// Rules: finished or approved → success; waiting on someone → warning;
/// in progress or scheduled → info; rejected, overdue or a deactivated
/// account → danger; drafts, ended or switched-off items → neutral.

/// Diet plan workflow status. A publication lock is a warning.
FitTone planStatusTone(
  AssignedClientPlanStatus status, {
  bool publicationLocked = false,
}) {
  if (publicationLocked) return FitTone.warning;
  return switch (status) {
    AssignedClientPlanStatus.published ||
    AssignedClientPlanStatus.approved => FitTone.success,
    AssignedClientPlanStatus.returned ||
    AssignedClientPlanStatus.locked => FitTone.warning,
    AssignedClientPlanStatus.submitted => FitTone.info,
    AssignedClientPlanStatus.draft ||
    AssignedClientPlanStatus.noPlan ||
    AssignedClientPlanStatus.unavailable => FitTone.neutral,
  };
}

/// A client's package membership.
FitTone membershipStatusTone(MembershipStatus status) => switch (status) {
  MembershipStatus.pending => FitTone.warning,
  MembershipStatus.scheduled => FitTone.info,
  MembershipStatus.active => FitTone.success,
  MembershipStatus.expired => FitTone.neutral,
};

/// The package status label the assigned-clients list receives
/// (see `AssignedClient.packageStatus`).
FitTone packageStatusLabelTone(String label) => switch (label) {
  'Active' => FitTone.success,
  'Pending' => FitTone.warning,
  'Scheduled' => FitTone.info,
  _ => FitTone.neutral,
};

/// Intake review status.
FitTone intakeStatusTone(ClientIntakeStatus status) => switch (status) {
  ClientIntakeStatus.submitted => FitTone.info,
  ClientIntakeStatus.reviewed => FitTone.success,
  ClientIntakeStatus.informationRequested => FitTone.warning,
};

/// The intake status label the assigned-clients list receives
/// (see `AssignedClient.intakeStatus`).
FitTone intakeStatusLabelTone(String label) => switch (label) {
  'Reviewed' => FitTone.success,
  'Pending information' => FitTone.warning,
  _ => FitTone.info,
};

/// Consultation status. Upcoming and scheduled are both "booked".
FitTone consultationStatusTone(ConsultationStatus status) => switch (status) {
  ConsultationStatus.scheduled => FitTone.info,
  ConsultationStatus.completed => FitTone.success,
  ConsultationStatus.cancelled => FitTone.neutral,
};

/// A package payment proof under review.
FitTone paymentStatusTone(packages.PaymentStatus status) => switch (status) {
  packages.PaymentStatus.pending => FitTone.warning,
  packages.PaymentStatus.verified => FitTone.success,
  packages.PaymentStatus.rejected => FitTone.danger,
};

/// An entry in the admin client payment history.
FitTone paymentHistoryTone(admin.PaymentStatus status) => switch (status) {
  admin.PaymentStatus.paid => FitTone.success,
  admin.PaymentStatus.pending => FitTone.warning,
  admin.PaymentStatus.rejected || admin.PaymentStatus.overdue => FitTone.danger,
};

/// An account that can be active or deactivated.
FitTone accountStatusTone({required bool active}) =>
    active ? FitTone.success : FitTone.danger;

/// A package in the catalogue; a switched-off package is not an error.
FitTone catalogueStatusTone({required bool active}) =>
    active ? FitTone.success : FitTone.neutral;

/// A saved meal in a dietitian's library; an archived meal is kept, not an
/// error, so it is neutral.
FitTone libraryMealStatusTone(LibraryMealStatus status) => switch (status) {
  LibraryMealStatus.active => FitTone.success,
  LibraryMealStatus.archived => FitTone.neutral,
};

/// Every role chip uses the brand tone.
const FitTone roleTone = FitTone.brand;

/// Support chat escalation status tone.
FitTone supportChatEscalationStatusTone(SupportChatEscalationStatus status) =>
    switch (status) {
      SupportChatEscalationStatus.notEscalated => FitTone.neutral,
      SupportChatEscalationStatus.escalated => FitTone.warning,
      SupportChatEscalationStatus.inProgress => FitTone.info,
      SupportChatEscalationStatus.resolved => FitTone.success,
      SupportChatEscalationStatus.closed => FitTone.neutral,
    };

/// Support chat escalation status label.
String supportChatEscalationStatusLabel(SupportChatEscalationStatus status) =>
    switch (status) {
      SupportChatEscalationStatus.notEscalated => 'Not escalated',
      SupportChatEscalationStatus.escalated => 'Escalated',
      SupportChatEscalationStatus.inProgress => 'In progress',
      SupportChatEscalationStatus.resolved => 'Resolved',
      SupportChatEscalationStatus.closed => 'Closed',
    };

/// What an escalation record says happened, for the dietitian who may read it.
String supportChatEscalationEventTitle(SupportChatEscalationStatus status) =>
    switch (status) {
      SupportChatEscalationStatus.notEscalated ||
      SupportChatEscalationStatus.escalated =>
        'Support staff shared this concern',
      SupportChatEscalationStatus.inProgress => 'Dietitian opened this concern',
      SupportChatEscalationStatus.resolved => 'Dietitian resolved this concern',
      SupportChatEscalationStatus.closed => 'This concern was closed',
    };

/// Support chat escalation status icon.
IconData supportChatEscalationStatusIcon(SupportChatEscalationStatus status) =>
    switch (status) {
      SupportChatEscalationStatus.notEscalated => Icons.schedule_rounded,
      SupportChatEscalationStatus.escalated =>
        Icons.notification_important_rounded,
      SupportChatEscalationStatus.inProgress => Icons.person_rounded,
      SupportChatEscalationStatus.resolved => Icons.check_circle_rounded,
      SupportChatEscalationStatus.closed => Icons.lock_outline_rounded,
    };

/// An account's Active / Inactive status.
class AccountStatusChip extends StatelessWidget {
  const AccountStatusChip({required this.active, this.icon, super.key});

  final bool active;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => StatusChip(
    label: active ? 'Active' : 'Inactive',
    tone: accountStatusTone(active: active),
    icon: icon,
  );
}

FitTone exchangeListStatusTone(ExchangeListStatus status) => switch (status) {
  ExchangeListStatus.active => FitTone.success,
  ExchangeListStatus.archived => FitTone.neutral,
};

/// Where a staff member's attendance for one shift stands. A shift nobody
/// checked in to is only stated, not judged.
FitTone attendanceStateTone(AttendanceState state) => switch (state) {
  AttendanceState.upcoming ||
  AttendanceState.checkInOpen ||
  AttendanceState.checkedIn => FitTone.info,
  AttendanceState.missingCheckout => FitTone.warning,
  AttendanceState.checkedOut => FitTone.success,
  AttendanceState.notCheckedIn ||
  AttendanceState.finishUnverified => FitTone.neutral,
};

FitTone attendanceArrivalTone(AttendanceArrival arrival) => switch (arrival) {
  AttendanceArrival.early => FitTone.info,
  AttendanceArrival.onTime => FitTone.success,
  AttendanceArrival.late => FitTone.warning,
};

/// An exception that was used or taken back is only stated.
FitTone attendanceExceptionTone(AttendanceExceptionStatus status) =>
    switch (status) {
      AttendanceExceptionStatus.approved => FitTone.success,
      AttendanceExceptionStatus.used => FitTone.info,
      AttendanceExceptionStatus.revoked => FitTone.neutral,
    };

/// Time worked after the scheduled end, which an admin decides on.
FitTone extraHoursTone(ExtraHoursStatus status) => switch (status) {
  ExtraHoursStatus.none => FitTone.neutral,
  ExtraHoursStatus.pending => FitTone.warning,
  ExtraHoursStatus.approved => FitTone.success,
  ExtraHoursStatus.rejected => FitTone.danger,
};

/// Today's goals on the client Home, taken together.
FitTone todayGoalsStatusTone(TodayGoalsStatus status) => switch (status) {
  TodayGoalsStatus.pending => FitTone.neutral,
  TodayGoalsStatus.inProgress => FitTone.info,
  TodayGoalsStatus.completed => FitTone.success,
};

/// How the client reported one planned meal. Null means not reported yet.
FitTone mealAdherenceTone(MealAdherenceStatus? status) => switch (status) {
  MealAdherenceStatus.followed => FitTone.success,
  MealAdherenceStatus.partlyFollowed => FitTone.warning,
  MealAdherenceStatus.replaced => FitTone.info,
  MealAdherenceStatus.skipped => FitTone.danger,
  null => FitTone.neutral,
};

/// The icon beside a meal's status, so the states differ without colour.
IconData mealAdherenceIcon(MealAdherenceStatus? status) => switch (status) {
  MealAdherenceStatus.followed => Icons.check_circle_outline_rounded,
  MealAdherenceStatus.partlyFollowed => Icons.adjust_rounded,
  MealAdherenceStatus.replaced => Icons.swap_horiz_rounded,
  MealAdherenceStatus.skipped => Icons.block_rounded,
  null => Icons.schedule_rounded,
};
