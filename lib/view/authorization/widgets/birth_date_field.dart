import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:nepali_utils/nepali_utils.dart';

import '../../../model/authorization/profile_age.dart';

class BirthDateField extends StatelessWidget {
  const BirthDateField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.age,
    this.validator,
    this.errorText,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final int? age;
  final FormFieldValidator<String>? validator;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  Future<void> _chooseDate(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _BirthDatePicker(initialDate: controller.text.trim()),
    );
    if (picked == null || !context.mounted) return;
    final value = _isoDate(picked);
    controller.text = value;
    onChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    enabled: enabled,
    keyboardType: TextInputType.datetime,
    textInputAction: TextInputAction.done,
    maxLength: 10,
    decoration: InputDecoration(
      labelText: 'Date of birth',
      hintText: 'YYYY-MM-DD',
      floatingLabelBehavior: FloatingLabelBehavior.always,
      helperText: age == null ? 'Example: 2000-05-14 (A.D.)' : 'Age $age',
      helperMaxLines: 2,
      errorText: errorText,
      errorMaxLines: 3,
      counterText: '',
      prefixIcon: const Icon(Icons.cake_outlined),
      suffixIcon: IconButton(
        tooltip: 'Choose date from calendar',
        onPressed: enabled ? () => _chooseDate(context) : null,
        icon: const Icon(Icons.calendar_month_outlined),
      ),
    ),
    onChanged: onChanged,
    validator: validator,
    onFieldSubmitted: onSubmitted,
  );
}

enum _BirthCalendar { english, nepali }

class _BirthDatePicker extends StatefulWidget {
  const _BirthDatePicker({required this.initialDate});

  final String initialDate;

  @override
  State<_BirthDatePicker> createState() => _BirthDatePickerState();
}

class _BirthDatePickerState extends State<_BirthDatePicker> {
  final _now = DateTime.now().toUtc();
  late final _first = _yearsAgo(121).add(const Duration(days: 1));
  late final _last = _yearsAgo(1);
  late DateTime _date = ageFromBirthDate(widget.initialDate, _now) == null
      ? DateTime.utc(_now.year - 25)
      : DateTime.parse('${widget.initialDate}T00:00:00Z');
  _BirthCalendar _calendar = _BirthCalendar.english;

  DateTime _yearsAgo(int years) {
    final year = _now.year - years;
    final days = DateUtils.getDaysInMonth(year, _now.month);
    return DateTime.utc(year, _now.month, min(_now.day, days));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final earliestNepali = NepaliDateTime.utc(NepaliDateTime.minYear);
    final canConvert = !_date.isBefore(earliestNepali.toDateTime());
    final nepaliFirst = _first.isBefore(earliestNepali.toDateTime())
        ? earliestNepali
        : _first.toNepaliDateTime();
    final nepaliDate = canConvert ? _date.toNepaliDateTime() : nepaliFirst;
    final nepaliSelected = _calendar == _BirthCalendar.nepali;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Choose your date of birth',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            SegmentedButton<_BirthCalendar>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: _BirthCalendar.english,
                  label: Text('English (A.D.)'),
                ),
                ButtonSegment(
                  value: _BirthCalendar.nepali,
                  label: Text('Nepali (B.S.)'),
                ),
              ],
              selected: {_calendar},
              onSelectionChanged: (selection) =>
                  setState(() => _calendar = selection.single),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 180,
              child: nepaliSelected
                  ? _NepaliDateWheels(
                      first: nepaliFirst,
                      last: _last.toNepaliDateTime(),
                      date: nepaliDate,
                      onChanged: (value) =>
                          setState(() => _date = value.toDateTime()),
                    )
                  : CupertinoTheme(
                      data: CupertinoThemeData(brightness: theme.brightness),
                      child: CupertinoDatePicker(
                        mode: CupertinoDatePickerMode.date,
                        dateOrder: DatePickerDateOrder.ymd,
                        initialDateTime: _localDate(_date),
                        minimumDate: _localDate(_first),
                        maximumDate: _localDate(_last),
                        minimumYear: _first.year,
                        maximumYear: _last.year,
                        onDateTimeChanged: (value) => setState(() {
                          _date = DateTime.utc(
                            value.year,
                            value.month,
                            value.day,
                          );
                        }),
                      ),
                    ),
            ),
            Text(
              canConvert
                  ? '${_isoDate(_date)} A.D.  /  ${_isoDate(nepaliDate)} B.S.'
                  : '${_isoDate(_date)} A.D. is outside the Nepali calendar range.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: nepaliSelected && !canConvert
                  ? null
                  : () => Navigator.of(context).pop(_date),
              child: const Text('Use date'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NepaliDateWheels extends StatelessWidget {
  const _NepaliDateWheels({
    required this.first,
    required this.last,
    required this.date,
    required this.onChanged,
  });

  final NepaliDateTime first;
  final NepaliDateTime last;
  final NepaliDateTime date;
  final ValueChanged<NepaliDateTime> onChanged;

  int _firstMonth(int year) => year == first.year ? first.month : 1;
  int _lastMonth(int year) => year == last.year ? last.month : 12;
  int _firstDay(int year, int month) =>
      year == first.year && month == first.month ? first.day : 1;
  int _lastDay(int year, int month) => year == last.year && month == last.month
      ? last.day
      : NepaliDateTime.utc(year, month).totalDays;

  void _select({int? year, int? month, int? day}) {
    final selectedYear = year ?? date.year;
    final selectedMonth = (month ?? date.month).clamp(
      _firstMonth(selectedYear),
      _lastMonth(selectedYear),
    );
    final selectedDay = (day ?? date.day).clamp(
      _firstDay(selectedYear, selectedMonth),
      _lastDay(selectedYear, selectedMonth),
    );
    onChanged(NepaliDateTime.utc(selectedYear, selectedMonth, selectedDay));
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: _DateWheel(
          label: 'Nepali year',
          first: first.year,
          last: last.year,
          selected: date.year,
          onChanged: (year) => _select(year: year),
        ),
      ),
      Expanded(
        flex: 2,
        child: _DateWheel(
          key: ValueKey(('month', date.year)),
          label: 'Nepali month',
          first: _firstMonth(date.year),
          last: _lastMonth(date.year),
          selected: date.month,
          format: (month) =>
              NepaliDateFormat.MMMM(Language.nepali)
                  .format(NepaliDateTime.utc(date.year, month)),
          onChanged: (month) => _select(month: month),
        ),
      ),
      Expanded(
        child: _DateWheel(
          key: ValueKey(('day', date.year, date.month)),
          label: 'Nepali day',
          first: _firstDay(date.year, date.month),
          last: _lastDay(date.year, date.month),
          selected: date.day,
          onChanged: (day) => _select(day: day),
        ),
      ),
    ],
  );
}

class _DateWheel extends StatefulWidget {
  const _DateWheel({
    super.key,
    required this.label,
    required this.first,
    required this.last,
    required this.selected,
    required this.onChanged,
    this.format,
  });

  final String label;
  final int first;
  final int last;
  final int selected;
  final ValueChanged<int> onChanged;
  final String Function(int)? format;

  @override
  State<_DateWheel> createState() => _DateWheelState();
}

class _DateWheelState extends State<_DateWheel> {
  late final _controller = FixedExtentScrollController(
    initialItem: widget.selected - widget.first,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: CupertinoPicker.builder(
      key: ValueKey(widget.label),
      itemExtent: 40,
      scrollController: _controller,
      childCount: widget.last - widget.first + 1,
      onSelectedItemChanged: (index) => widget.onChanged(widget.first + index),
      itemBuilder: (context, index) {
        final value = widget.first + index;
        return Center(child: Text(widget.format?.call(value) ?? '$value'));
      },
    ),
  );
}

DateTime _localDate(DateTime date) => DateTime(date.year, date.month, date.day);

String _isoDate(DateTime date) => date.toIso8601String().substring(0, 10);
