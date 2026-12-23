import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/staff/admin_staff_shift.dart';
import '../../../repo/staff/admin_shift_repository.dart';
import '../../../viewmodel/staff/admin_shift_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../../staff/widgets/team_schedule_day.dart';
import '../../staff/widgets/team_schedule_view.dart';
import 'staff_shift_form_page.dart';

/// The staff schedule for admins: the same week the staff see, with adding,
/// changing and cancelling shifts. The server decides what may be changed.
class StaffShiftManagementPage extends ConsumerStatefulWidget {
  const StaffShiftManagementPage({super.key});

  static const addKey = Key('admin_shift_add');
  static Key menuKey(String shiftId) => ValueKey('admin_shift_menu_$shiftId');

  @override
  ConsumerState<StaffShiftManagementPage> createState() =>
      _StaffShiftManagementPageState();
}

class _StaffShiftManagementPageState
    extends ConsumerState<StaffShiftManagementPage> {
  bool _cancelling = false;

  Future<void> _openForm([AdminStaffShift? shift]) async {
    final change = await Navigator.of(context).push<ShiftChange>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StaffShiftFormPage(
          shift: shift,
          day: ref.read(adminShiftsProvider).selectedDay,
        ),
      ),
    );
    if (change != null && mounted) await _showChange(change);
  }

  Future<void> _cancel(AdminStaffShift shift) async {
    if (_cancelling) return;
    final confirmed = await confirmAction(
      context,
      title: 'Cancel this shift?',
      message:
          '${shift.staffName}, ${shift.type.label}, '
          '${DateFormat.MMMMEEEEd().format(shift.date)}. It leaves the team '
          'schedule. A record of it is kept.',
      cancelLabel: 'Keep shift',
      confirmLabel: 'Cancel shift',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _cancelling = true);
    ShiftChange change;
    try {
      await ref.read(adminShiftRepositoryProvider).cancel(shift);
      change = (
        message: 'Shift cancelled.',
        tone: FitTone.success,
        day: shift.date,
      );
    } catch (error) {
      change = (
        message: shiftChangeError(error),
        tone: FitTone.danger,
        day: shift.date,
      );
    }
    if (!mounted) return;
    setState(() => _cancelling = false);
    await _showChange(change);
  }

  /// Says what happened, then reads the schedule again: it shows only what
  /// the server has, also after a change that could not be confirmed.
  Future<void> _showChange(ShiftChange change) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showMessage(change.message, tone: change.tone);
    final error = await ref
        .read(adminShiftsProvider.notifier)
        .reloadAt(change.day);
    if (error == null || !mounted) return;
    messenger.showMessage(
      '${change.message} The schedule could not be refreshed. Pull down to '
      'try again.',
      tone: FitTone.warning,
    );
  }

  @override
  Widget build(BuildContext context) {
    final loaded = ref.watch(
      adminShiftsProvider.select((schedule) => schedule.week.hasValue),
    );
    return Scaffold(
      appBar: const FitAppBar(title: 'Staff shifts'),
      floatingActionButton: loaded
          ? FloatingActionButton.extended(
              key: StaffShiftManagementPage.addKey,
              onPressed: _cancelling ? null : _openForm,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add shift'),
            )
          : null,
      body: Column(
        children: [
          if (_cancelling) const LinearProgressIndicator(),
          Expanded(
            child: TeamScheduleView(
              provider: adminShiftsProvider,
              hasFab: true,
              marksOf: (week) => (
                isMarked: (day) => week.startingOn(day).isNotEmpty,
                dayLabel: 'has shifts',
                summary: switch (week.shiftCount) {
                  0 => null,
                  1 => '1 shift in this week',
                  final count => '$count shifts in this week',
                },
              ),
              dayBuilder: (week, day) => TeamScheduleDay(
                week: week,
                day: day,
                gapMessage:
                    'No shift covers this hour. FitNep cannot record who '
                    'covers it yet.',
                tileBuilder: (shift) => _ShiftTile(
                  shift: shift as AdminStaffShift,
                  onEdit: _cancelling ? null : _openForm,
                  onCancel: _cancelling ? null : _cancel,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShiftTile extends StatelessWidget {
  const _ShiftTile({
    required this.shift,
    required this.onEdit,
    required this.onCancel,
  });

  final AdminStaffShift shift;

  /// Both null while another change is being saved.
  final ValueChanged<AdminStaffShift>? onEdit;
  final ValueChanged<AdminStaffShift>? onCancel;

  @override
  Widget build(BuildContext context) => FitPanelTile(
    key: ValueKey('admin_shift_${shift.id}'),
    leading: FitAvatar(name: shift.staffName),
    title: shift.staffName,
    details: [
      if (!shift.staffActive)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xxs),
          child: StatusChip(
            label: 'Inactive account',
            tone: accountStatusTone(active: false),
          ),
        ),
      if (!shift.canChange) const Text('Started, so it can’t be changed'),
    ],
    trailing: shift.canChange
        ? PopupMenuButton<ValueChanged<AdminStaffShift>>(
            key: StaffShiftManagementPage.menuKey(shift.id),
            enabled: onEdit != null && onCancel != null,
            tooltip: 'Change ${shift.staffName}’s shift',
            onSelected: (action) => action(shift),
            itemBuilder: (_) => [
              PopupMenuItem(value: onEdit, child: const Text('Edit shift')),
              PopupMenuItem(value: onCancel, child: const Text('Cancel shift')),
            ],
          )
        : null,
  );
}
