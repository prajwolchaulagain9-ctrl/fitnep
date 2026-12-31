import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';

/// A date and a time in Nepal, chosen with the pickers in a form.
class NepalDateTimeField extends StatefulWidget {
  const NepalDateTimeField({
    required this.label,
    required this.firstDate,
    required this.lastDate,
    required this.onChanged,
    this.initialDate,
    this.suggestedDate,
    this.suggestedTime = const TimeOfDay(hour: 9, minute: 0),
    this.enabled = true,
    super.key,
  });

  /// "Start" gives "Start date" and "Start time".
  final String label;
  final DateTime firstDate;
  final DateTime lastDate;

  /// Filled in from the beginning.
  final DateTime? initialDate;

  /// Where the pickers open; nothing is filled in.
  final DateTime? suggestedDate;
  final TimeOfDay suggestedTime;
  final bool enabled;

  /// The Nepal wall-clock time, or null until both parts are chosen.
  final ValueChanged<DateTime?> onChanged;

  @override
  State<NepalDateTimeField> createState() => _NepalDateTimeFieldState();
}

class _NepalDateTimeFieldState extends State<NepalDateTimeField> {
  final _dateText = TextEditingController();
  final _timeText = TextEditingController();
  DateTime? _date;
  TimeOfDay? _time;

  @override
  void initState() {
    super.initState();
    if (widget.initialDate case final date?) _setDate(date);
  }

  @override
  void dispose() {
    _dateText.dispose();
    _timeText.dispose();
    super.dispose();
  }

  void _setDate(DateTime date) {
    _date = date;
    _dateText.text = DateFormat.yMMMMEEEEd().format(date);
  }

  void _notify() {
    final (date, time) = (_date, _time);
    widget.onChanged(
      date == null || time == null
          ? null
          : DateTime.utc(
              date.year,
              date.month,
              date.day,
              time.hour,
              time.minute,
            ),
    );
  }

  Future<void> _pickDate() async {
    final wanted = _date ?? widget.suggestedDate ?? widget.firstDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: wanted.isBefore(widget.firstDate)
          ? widget.firstDate
          : wanted.isAfter(widget.lastDate)
          ? widget.lastDate
          : wanted,
      firstDate: widget.firstDate,
      lastDate: widget.lastDate,
    );
    if (picked == null || !mounted) return;
    setState(
      () => _setDate(DateTime.utc(picked.year, picked.month, picked.day)),
    );
    _notify();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time ?? widget.suggestedTime,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _time = picked;
      _timeText.text = formatTime(
        DateTime.utc(2000, 1, 1, picked.hour, picked.minute),
      );
    });
    _notify();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.lg,
    children: [
      TextFormField(
        controller: _dateText,
        readOnly: true,
        minLines: 1,
        maxLines: 3, // Large text wraps instead of being cut off.
        enabled: widget.enabled,
        onTap: _pickDate,
        decoration: InputDecoration(
          labelText: '${widget.label} date',
          suffixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        validator: (_) => _date == null ? 'Choose the date.' : null,
      ),
      TextFormField(
        controller: _timeText,
        readOnly: true,
        enabled: widget.enabled,
        onTap: _pickTime,
        decoration: InputDecoration(
          labelText: '${widget.label} time',
          helperText: 'Nepal time',
          suffixIcon: const Icon(Icons.schedule_rounded),
        ),
        validator: (_) => _time == null ? 'Choose the time.' : null,
      ),
    ],
  );
}
