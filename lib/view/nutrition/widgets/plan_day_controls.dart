import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<int?> showPlanDayPicker(
  BuildContext context, {
  required int dayCount,
  required int selectedIndex,
}) => showModalBottomSheet<int>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) =>
      _PlanDayPicker(dayCount: dayCount, initialIndex: selectedIndex),
);

class _PlanDayPicker extends StatefulWidget {
  const _PlanDayPicker({required this.dayCount, required this.initialIndex});

  final int dayCount;
  final int initialIndex;

  @override
  State<_PlanDayPicker> createState() => _PlanDayPickerState();
}

class _PlanDayPickerState extends State<_PlanDayPicker> {
  late final _controller = FixedExtentScrollController(
    initialItem: widget.initialIndex,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final itemHeight = MediaQuery.textScalerOf(context).scale(24) + 24;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('Select plan day', style: theme.textTheme.titleLarge),
            SizedBox(
              height: (itemHeight * 4).clamp(144.0, 230.0),
              child: CupertinoPicker(
                scrollController: _controller,
                itemExtent: itemHeight,
                onSelectedItemChanged: null,
                selectionOverlay: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                children: [
                  for (var day = 1; day <= widget.dayCount; day++)
                    Center(
                      child: Text(
                        'Day $day',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                ],
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(
                _controller.hasClients
                    ? _controller.selectedItem
                    : widget.initialIndex,
              ),
              child: const Text('Select day'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<int?> showAddPlanDays(BuildContext context, int availableDays) =>
    showDialog<int>(
      context: context,
      builder: (_) => _AddPlanDays(availableDays: availableDays),
    );

class _AddPlanDays extends StatefulWidget {
  const _AddPlanDays({required this.availableDays});

  final int availableDays;

  @override
  State<_AddPlanDays> createState() => _AddPlanDaysState();
}

class _AddPlanDaysState extends State<_AddPlanDays> {
  final _count = TextEditingController(text: '1');
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  void _add() {
    if (_form.currentState!.validate()) {
      Navigator.of(context).pop(int.parse(_count.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add days'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _count,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Number of days',
          helperText: 'Up to ${widget.availableDays} more',
        ),
        validator: (text) {
          final days = int.tryParse(text ?? '');
          return days != null && days >= 1 && days <= widget.availableDays
              ? null
              : 'Enter 1 to ${widget.availableDays}.';
        },
        onFieldSubmitted: (_) => _add(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _add, child: const Text('Add days')),
    ],
  );
}
