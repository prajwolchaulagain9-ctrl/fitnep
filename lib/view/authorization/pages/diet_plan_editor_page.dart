import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_conflicts.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../nutrition/widgets/plan_changes_requested.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/diet_plan_client_context.dart';
import '../widgets/diet_plan_meal_dialog.dart';
import '../widgets/diet_plan_meal_widgets.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../repo/shared/friendly_error.dart';

class DietPlanEditorPage extends ConsumerStatefulWidget {
  const DietPlanEditorPage({
    required this.clientId,
    required this.viewerId,
    required this.onSave,
    this.plan,
    this.revisionContext,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final Map<String, dynamic>? plan;
  final ReturnedPlanRevisionContext? revisionContext;
  final Future<void> Function(Map<String, dynamic>) onSave;

  @override
  ConsumerState<DietPlanEditorPage> createState() => _DietPlanEditorPageState();
}

class _DietPlanEditorPageState extends ConsumerState<DietPlanEditorPage> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.plan?['title'] as String?,
  );
  late final _description = TextEditingController(
    text: widget.plan?['description'] as String?,
  );
  late final _days = switch (widget.plan?['days']) {
    null => List.generate(DietPlanDay.count, (index) => DietPlanDay(index + 1)),
    final value => DietPlanDay.fromJson(value),
  };
  int _dayIndex = 0;
  bool _saving = false;
  String? _error;

  bool get _legacy => widget.plan != null && widget.plan?['days'] == null;
  DietPlanDay get _currentDay => _days[_dayIndex];

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final valid = _form.currentState!.validate();
    final empty = !_legacy && _days.every((day) => day.meals.isEmpty);
    if (!valid || empty) {
      setState(
        () => _error = empty ? 'Add at least one meal before saving.' : null,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        if (!_legacy) 'days': _days.map((day) => day.toJson()).toList(),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = friendlyErrorMessage(error, action: 'save the plan');
          _saving = false;
        });
      }
    }
  }

  void _selectDay(int index) => setState(() => _dayIndex = index);

  Future<void> _editMeal([int? index]) async {
    final day = _currentDay;
    final meal = await showDialog<DietPlanMeal>(
      context: context,
      builder: (_) => DietPlanMealDialog(
        intakeAccess: (clientId: widget.clientId, viewerId: widget.viewerId),
        meal: index == null ? null : day.meals[index],
      ),
    );
    if (meal == null || !mounted) return;
    final meals = [...day.meals];
    if (index == null) {
      meals.add(meal);
    } else {
      meals[index] = meal;
    }
    // Meals are ordered by meal type; clock times are not part of the plan.
    meals.sort((a, b) => a.type.index.compareTo(b.type.index));
    setState(() {
      _days[day.number - 1] = DietPlanDay(day.number, meals);
      _error = null;
    });
  }

  void _removeMeal(int index) {
    final day = _currentDay;
    final meals = [...day.meals]..removeAt(index);
    setState(() => _days[_dayIndex] = DietPlanDay(day.number, meals));
  }

  Future<void> _copyDay() async {
    final source = _currentDay;
    final destinations = await showDialog<Set<int>>(
      context: context,
      builder: (_) => _CopyDayDialog(source: source, days: _days),
    );
    if (destinations == null || !mounted) return;
    setState(() {
      for (final number in destinations) {
        _days[number - 1] = DietPlanDay(number, List.of(source.meals));
      }
      _error = null;
    });
    final count = destinations.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Day ${source.number} copied to $count ${count == 1 ? 'day' : 'days'}.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider).value;
    if (session?.uid != widget.viewerId ||
        !AuthorizationService(session?.role)
            .hasPermission('manage_diet_plans')) {
      return Scaffold(
        appBar: AppBar(title: const Text('Diet plan')),
        body: const Center(
          child: Text('You do not have permission to access this feature.'),
        ),
      );
    }
    final intake = ref.watch(
      clientIntakeProvider((
        clientId: widget.clientId,
        viewerId: widget.viewerId,
      )),
    );
    final checks = DietPlanChecks(intake.asData?.value);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.plan == null ? 'New 15-day diet plan' : 'Edit diet plan',
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 860;
                  final clientContext = DietPlanClientContext(
                    clientId: widget.clientId,
                    viewerId: widget.viewerId,
                    collapsible: !wide,
                  );
                  final editor = SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (PlanChangesRequested.isNeeded(widget.plan)) ...[
                            PlanChangesRequested(
                              plan: widget.plan,
                              revisionContext: widget.revisionContext,
                            ),
                            const SizedBox(height: 16),
                          ],
                          TextFormField(
                            controller: _title,
                            maxLength: 120,
                            decoration: const InputDecoration(
                              labelText: 'Plan title',
                              counterText: '',
                            ),
                            validator: (value) => value!.trim().isEmpty
                                ? 'Enter a plan title.'
                                : null,
                          ),
                          if (!wide) ...[
                            const SizedBox(height: 16),
                            clientContext,
                          ],
                          if (_legacy) ...[
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _description,
                              maxLength: 10000,
                              minLines: 4,
                              maxLines: 8,
                              decoration: const InputDecoration(
                                labelText: 'Diet plan',
                              ),
                              validator: (value) => value!.trim().isEmpty
                                  ? 'Enter the diet plan.'
                                  : null,
                            ),
                          ] else ...[
                            const SizedBox(height: 20),
                            _buildDay(context, checks),
                          ],
                        ],
                      ),
                    ),
                  );
                  return IgnorePointer(
                    ignoring: _saving,
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: editor),
                              SizedBox(
                                width: 300,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    0,
                                    16,
                                    16,
                                    16,
                                  ),
                                  child: clientContext,
                                ),
                              ),
                            ],
                          )
                        : editor,
                  );
                },
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (_saving) const LinearProgressIndicator(),
                if (_error case final error?)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving draft…' : 'Save draft'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDay(BuildContext context, DietPlanChecks checks) {
    final day = _currentDay;
    final warningDays = {
      for (final day in _days)
        if (day.meals.any(checks.hasUnacknowledgedWarning)) day.number,
    };
    final theme = Theme.of(context);
    final warning = fitToneColors(context, FitTone.warning);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitCard(
          key: const Key('diet_plan_day_header'),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const IconBadge(
                    icon: Icons.calendar_month_outlined,
                    size: 36,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Day ${day.number} of ${_days.length}',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  StatusChip(
                    label: day.meals.length == 1
                        ? '1 meal'
                        : '${day.meals.length} meals',
                    tone: day.meals.isEmpty ? FitTone.neutral : FitTone.brand,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      value: _dayIndex,
                      items: [
                        for (final (index, day) in _days.indexed)
                          DropdownMenuItem(
                            value: index,
                            child: Text(
                              'Day ${day.number}'
                              '${warningDays.contains(day.number) ? ' · Food warnings' : ''}',
                            ),
                          ),
                      ],
                      onChanged: (index) => _selectDay(index!),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous day',
                    onPressed: _dayIndex == 0
                        ? null
                        : () => _selectDay(_dayIndex - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  IconButton(
                    tooltip: 'Next day',
                    onPressed: _dayIndex == _days.length - 1
                        ? null
                        : () => _selectDay(_dayIndex + 1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (warningDays.isNotEmpty) ...[
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: warning.background,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, color: warning.foreground),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'Resolve or acknowledge food warnings before submitting for review.',
                        style: TextStyle(color: warning.foreground),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: day.meals.length >= DietPlanDay.maxMeals
                  ? null
                  : _editMeal,
              icon: const Icon(Icons.add),
              label: const Text('Add meal'),
            ),
            OutlinedButton.icon(
              onPressed: day.meals.isEmpty ? null : _copyDay,
              icon: const Icon(Icons.copy_outlined),
              label: const Text('Copy day'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          child: Column(
            key: ValueKey(day.number),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (day.meals.isEmpty)
                const FitCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: IconBadge(
                      icon: Icons.restaurant_menu_outlined,
                      tone: FitTone.neutral,
                    ),
                    title: Text('No meals scheduled'),
                  ),
                ),
              for (final (index, meal) in day.meals.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FitCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: ListTile(
                      leading: const IconBadge(
                        icon: Icons.restaurant_rounded,
                        size: 36,
                      ),
                      title: Text(meal.type.label),
                      subtitle: DietPlanMealDetails(
                        meal: meal,
                        hasFoodWarnings: checks.hasUnacknowledgedWarning(meal),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Edit ${meal.type.label.toLowerCase()}',
                            onPressed: () => _editMeal(index),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          IconButton(
                            tooltip: 'Remove ${meal.type.label.toLowerCase()}',
                            onPressed: () => _removeMeal(index),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CopyDayDialog extends StatefulWidget {
  const _CopyDayDialog({required this.source, required this.days});

  final DietPlanDay source;
  final List<DietPlanDay> days;

  @override
  State<_CopyDayDialog> createState() => _CopyDayDialogState();
}

class _CopyDayDialogState extends State<_CopyDayDialog> {
  final _selected = <int>{};

  @override
  Widget build(BuildContext context) {
    final days = widget.days.where((day) => day.number != widget.source.number);
    final overwrites = days.any(
      (day) => day.meals.isNotEmpty && _selected.contains(day.number),
    );
    return AlertDialog(
      scrollable: true,
      title: Text('Copy day ${widget.source.number}'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Choose destination days. Copying replaces any meals on those days.',
            ),
            TextButton(
              onPressed:
                  days.any(
                    (day) =>
                        day.meals.isEmpty && !_selected.contains(day.number),
                  )
                  ? () => setState(
                      () => _selected.addAll(
                        days
                            .where((day) => day.meals.isEmpty)
                            .map((day) => day.number),
                      ),
                    )
                  : null,
              child: const Text('Select empty days'),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final day in days)
                  FilterChip(
                    label: Text(
                      'Day ${day.number}${day.meals.isEmpty ? '' : ' (has meals)'}',
                    ),
                    selected: _selected.contains(day.number),
                    onSelected: (selected) => setState(() {
                      if (selected) {
                        _selected.add(day.number);
                      } else {
                        _selected.remove(day.number);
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
