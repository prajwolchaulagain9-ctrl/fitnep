import 'package:flutter/material.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../repo/notifications/reminder_preferences_repository.dart';

class WeightReminderScheduleDialog extends StatefulWidget {
  const WeightReminderScheduleDialog({required this.current, super.key});

  final WeightReminderSchedule? current;

  @override
  State<WeightReminderScheduleDialog> createState() =>
      _WeightReminderScheduleDialogState();
}

class _WeightReminderScheduleDialogState
    extends State<WeightReminderScheduleDialog> {
  final _form = GlobalKey<FormState>();
  DateTime? _date;
  TimeOfDay? _time;
  int? _days;
  String? _dueError;

  @override
  void initState() {
    super.initState();
    if (widget.current case final schedule?) {
      final wall = nepalWallClock(schedule.firstDueAt);
      if (schedule.firstDueAt.isAfter(DateTime.now())) {
        _date = DateTime(wall.year, wall.month, wall.day);
      }
      _time = TimeOfDay.fromDateTime(wall);
    }
  }

  Future<void> _pickDate() async {
    final wall = nepalWallClock(DateTime.now());
    final today = DateTime(wall.year, wall.month, wall.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date != null && !_date!.isBefore(today) ? _date! : today,
      firstDate: today,
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime:
          _time ?? TimeOfDay.fromDateTime(nepalWallClock(DateTime.now())),
    );
    if (mounted && picked != null) setState(() => _time = picked);
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final date = _date;
    final time = _time;
    final due = date == null || time == null
        ? null
        : nepalWallClockToUtc(
            DateTime.utc(
              date.year,
              date.month,
              date.day,
              time.hour,
              time.minute,
            ),
          );
    if (due == null || !due.isAfter(DateTime.now())) {
      setState(
        () => _dueError = 'Choose a future date and time in Nepal time.',
      );
      return;
    }
    _form.currentState!.save();
    Navigator.of(context)
        .pop<WeightReminderSchedule>((everyDays: _days!, firstDueAt: due));
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    return AlertDialog(
      title: const Text('Weight update schedule'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                initialValue: widget.current?.everyDays.toString(),
                decoration: const InputDecoration(
                  labelText: 'Repeat every (days)',
                ),
                keyboardType: TextInputType.number,
                validator: (value) {
                  final days = int.tryParse(value?.trim() ?? '');
                  return days == null || days < 1 || days > 365
                      ? 'Enter 1 to 365 days.'
                      : null;
                },
                onSaved: (value) => _days = int.parse(value!.trim()),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _pickDate,
                child: Text(
                  _date == null
                      ? 'Choose first due date'
                      : localizations.formatMediumDate(_date!),
                ),
              ),
              OutlinedButton(
                onPressed: _pickTime,
                child: Text(
                  _time == null
                      ? 'Choose first due time (NPT)'
                      : '${_time!.format(context)} NPT',
                ),
              ),
              if (_dueError case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _save, child: const Text('Save schedule')),
      ],
    );
  }
}
