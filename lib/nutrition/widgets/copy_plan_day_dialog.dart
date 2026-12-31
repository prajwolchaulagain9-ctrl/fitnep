import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

Future<Set<int>?> showCopyPlanDay(
  BuildContext context, {
  required int sourceIndex,
  required List<bool> occupiedDays,
}) => showDialog<Set<int>>(
  context: context,
  builder: (_) => _CopyPlanDayDialog(sourceIndex, occupiedDays),
);

class _CopyPlanDayDialog extends StatefulWidget {
  const _CopyPlanDayDialog(this.sourceIndex, this.occupiedDays);

  final int sourceIndex;
  final List<bool> occupiedDays;

  @override
  State<_CopyPlanDayDialog> createState() => _CopyPlanDayDialogState();
}

class _CopyPlanDayDialogState extends State<_CopyPlanDayDialog> {
  final _selected = <int>{};

  @override
  Widget build(BuildContext context) {
    final days = widget.occupiedDays.indexed.where(
      (day) => day.$1 != widget.sourceIndex,
    );
    final emptyDays = days.where((day) => !day.$2).map((day) => day.$1);
    final overwrites = _selected.any((day) => widget.occupiedDays[day]);
    return AlertDialog(
      scrollable: true,
      title: Text('Copy day ${widget.sourceIndex + 1}'),
      content: SizedBox(
        width: AppLayout.dialogWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Copying replaces any meals on the selected days.'),
            TextButton(
              onPressed: emptyDays.any((day) => !_selected.contains(day))
                  ? () => setState(() => _selected.addAll(emptyDays))
                  : null,
              child: const Text('Select empty days'),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, hasMeals) in days)
                  FilterChip(
                    label: Text(
                      'Day ${index + 1}${hasMeals ? ' (has meals)' : ''}',
                    ),
                    selected: _selected.contains(index),
                    onSelected: (selected) => setState(() {
                      if (selected) {
                        _selected.add(index);
                      } else {
                        _selected.remove(index);
                      }
                    }),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: Text(overwrites ? 'Replace meals and copy' : 'Copy meals'),
        ),
      ],
    );
  }
}
