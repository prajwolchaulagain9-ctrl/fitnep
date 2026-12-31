import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/nutrition/day_plan_food_checks.dart';
import '../../../model/nutrition/diet_plan_day.dart';
import '../../../model/nutrition/diet_plan_food.dart' show DietPlanFood;
import '../../../model/nutrition/food_catalogue_item.dart';
import '../../../repo/nutrition/food_catalogue_repository.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/diet_plan_days_editor.dart';
import '../widgets/diet_plan_days_view.dart';
import '../widgets/exchange_substitution.dart';
import '../widgets/plan_changes_requested.dart';
import '../widgets/plan_editor_frame.dart';
import '../widgets/plan_meal_library_actions.dart';
import '../widgets/unconfirmed_tags_notice.dart';
import 'manage_food_alternatives_page.dart';

/// What the builder hands to its owner when the dietitian saves.
typedef DietPlanBuilderResult = ({
  String title,
  String description,
  List<DietPlanDay> days,
});

/// The written food-warning acknowledgements in [days], in the diet plan
/// workflow's `food_acknowledgements` shape (one entry per food and
/// conflict).
List<Map<String, Object>> planFoodAcknowledgements(List<DietPlanDay> days) {
  final seen = <String>{};
  return [
    for (final day in days)
      for (final meal in day.meals)
        for (final food in meal.foods)
          for (final entry in food.acknowledgements.entries)
            if (entry.value.trim().isNotEmpty &&
                seen.add('${food.foodId}\u0000${entry.key}'))
              {
                'food_id': food.foodId,
                'conflict': entry.key,
                'reason': entry.value.trim(),
              },
  ];
}

/// Durations offered as one tap; anything else is a custom duration.
const planDurationPresets = [7, 15, 30];

/// The meals every new day starts with. Names stay editable, and meals can be
/// added, removed, renamed and reordered per day.
const defaultPlanMealTitles = [
  'Early Morning',
  'Breakfast',
  'Lunch',
  'Snack',
  'Dinner',
];

/// The Diet Plan Builder: one editor, preview and validation for every new
/// day-wise diet plan and for shared templates.
///
/// A client plan is saved as a draft through the existing diet plan
/// workflow; submission, staff review and publication are unchanged. A
/// template is saved to the shared template library. Plans started from a
/// template receive a copy of its days, so later template changes never
/// reach them.
class DietPlanBuilderPage extends ConsumerStatefulWidget {
  const DietPlanBuilderPage({
    required this.onSave,
    this.title = '',
    this.description = '',
    this.initialDays,
    this.clientId,
    this.clientName,
    this.viewerId,
    this.plan,
    this.sourceTemplateTitle,
    this.revisionContext,
    this.isTemplate = false,
    super.key,
  });

  /// Saves the content. Returns an error message to show, or null when the
  /// content was saved and the builder may close.
  final Future<String?> Function(DietPlanBuilderResult result) onSave;
  final String title;
  final String description;

  /// Null starts a blank 15-day plan.
  final List<DietPlanDay>? initialDays;

  /// The client a plan is for; shows their intake beside the editor.
  final String? clientId;
  final String? clientName;
  final String? viewerId;

  /// The stored plan being edited, if any.
  final Map<String, dynamic>? plan;

  /// Set when the dietitian started from a shared template.
  final String? sourceTemplateTitle;

  /// The client a returned plan belongs to, shown with the reviewer's note.
  final ReturnedPlanRevisionContext? revisionContext;
  final bool isTemplate;

  static List<DietPlanDay> blankDays([int count = 15]) => [
    for (var day = 0; day < count; day++)
      DietPlanDay(
        meals: [
          for (final title in defaultPlanMealTitles) DietPlanMeal(title: title),
        ],
      ),
  ];

  @override
  ConsumerState<DietPlanBuilderPage> createState() =>
      _DietPlanBuilderPageState();
}

class _DietPlanBuilderPageState extends ConsumerState<DietPlanBuilderPage> {
  final _formKey = GlobalKey<FormState>();
  final _daysKey = GlobalKey<DietPlanDaysEditorState>();
  late final _title = TextEditingController(text: widget.title);
  late final _description = TextEditingController(text: widget.description);
  late final _initialDays = widget.initialDays?.isNotEmpty == true
      ? widget.initialDays!
      : DietPlanBuilderPage.blankDays();
  late int _dayCount = _initialDays.length;
  bool _saving = false;
  String? _error;

  /// Current FitNep catalogue foods, by exact food ID. Their allergen tags
  /// replace the ones saved in the plan, which may be missing or out of date,
  /// as on the server (`planFoodAllergenTags`). Loaded once, only when the
  /// plan has a catalogue food and the client's intake is checked.
  Map<String, FoodCatalogueItem>? _catalogue;
  bool _catalogueLoading = false;
  bool _catalogueFailed = false;

  bool get _checksIntake =>
      !widget.isTemplate && widget.clientId != null && widget.viewerId != null;

  /// Manual and custom foods never use catalogue tags: the server keeps
  /// their own stored tags.
  static bool _usesCatalogueTags(DietPlanFood food) =>
      !food.isManual && !food.isCustom;

  Iterable<DietPlanFood> get _catalogueFoods => [
    for (final day in _daysKey.currentState?.days ?? _initialDays)
      for (final meal in day.meals) ...meal.foods,
  ].where(_usesCatalogueTags);

  @override
  void initState() {
    super.initState();
    if (_checksIntake && _catalogueFoods.isNotEmpty) {
      _catalogueLoading = true;
      _fetchCatalogue();
    }
  }

  void _loadCatalogue() {
    if (_catalogueLoading) return;
    setState(() {
      _catalogueLoading = true;
      _catalogueFailed = false;
    });
    _fetchCatalogue();
  }

  Future<void> _fetchCatalogue() async {
    try {
      final foods = await ref.read(foodCatalogueRepositoryProvider).search('');
      if (!mounted) return;
      setState(() {
        _catalogue = {
          for (final food in foods)
            if (!food.isCustom) food.id: food,
        };
        _catalogueLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _catalogueFailed = true;
        _catalogueLoading = false;
      });
    }
  }

  /// [DayPlanFoodChecks.conflicts] with the catalogue's current tags, matched
  /// by exact food ID only. The saved tags are used for a food the catalogue
  /// no longer lists, and until the catalogue has loaded.
  Map<String, String> _conflicts(DayPlanFoodChecks checks, DietPlanFood food) {
    if (!_usesCatalogueTags(food)) return checks.conflicts(food);
    final entry = _catalogue?[food.foodId];
    if (entry == null) {
      if (_catalogue == null && !_catalogueLoading && !_catalogueFailed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadCatalogue();
        });
      }
      return checks.conflicts(food);
    }
    return checks.conflicts(food, allergenTags: entry.allergenTags);
  }

  /// Whether the tags [_conflicts] uses for this food are known: the current
  /// catalogue lists it, or has loaded without it and the food has saved tags.
  bool _tagsConfirmed(DietPlanFood food) {
    if (!_usesCatalogueTags(food)) return true;
    final catalogue = _catalogue;
    return catalogue != null &&
        (catalogue.containsKey(food.foodId) || food.allergenTags.isNotEmpty);
  }

  /// Catalogue foods whose allergen tags could not be confirmed: the
  /// catalogue is still loading or failed, or it no longer lists a food that
  /// has no saved tags to fall back on.
  List<String> get _unconfirmedFoodNames {
    final catalogue = _catalogue;
    return {
      for (final food in _catalogueFoods)
        if (catalogue == null ||
            food.allergenTags.isEmpty && !catalogue.containsKey(food.foodId))
          food.name,
    }.toList();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _setDuration(int count) async {
    final editor = _daysKey.currentState;
    if (editor == null || count == editor.dayCount) return;
    if (count < editor.dayCount) {
      final removed = [
        for (var index = count; index < editor.dayCount; index++)
          if (editor.dayHasContent(index)) index + 1,
      ];
      if (removed.isNotEmpty) {
        final confirmed = await confirmAction(
          context,
          dialogKey: const Key('plan_duration_confirm'),
          title: 'Shorten the plan to $count days?',
          message:
              'Days ${count + 1}–${editor.dayCount} will be removed, '
              'including the meals planned on '
              '${removed.length == 1 ? 'day ${removed.first}' : '${removed.length} of them'}.',
          confirmLabel: 'Remove days',
          destructive: true,
        );
        if (!confirmed || !mounted) return;
      }
    }
    _daysKey.currentState?.setDayCount(count);
  }

  Future<void> _customDuration() async {
    final count = await showDialog<int>(
      context: context,
      builder: (_) => _CustomDurationDialog(initial: _dayCount),
    );
    if (count != null && mounted) await _setDuration(count);
  }

  void _preview() {
    final days = _daysKey.currentState?.days ?? _initialDays;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DietPlanPreviewPage(
          title: _title.text.trim(),
          description: _description.text.trim(),
          days: days,
          isTemplate: widget.isTemplate,
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final formValid = _formKey.currentState!.validate();
    final editor = _daysKey.currentState!;
    final dayError = editor.validate();
    final customFoods =
        widget.isTemplate &&
        editor.days.any(
          (day) => day.meals.any(
            (meal) => meal.foods.any((f) => f.isCustom || f.isManual),
          ),
        );
    if (!formValid || dayError != null || customFoods) {
      setState(
        () => _error = customFoods
            ? 'Shared templates can use FitNep catalogue foods only. '
                  'Replace custom or manually added foods before saving.'
            : dayError,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await widget.onSave((
      title: _title.text.trim(),
      description: _description.text.trim(),
      days: editor.days,
    ));
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider).value;
    final permissions = AuthorizationService(session?.role);
    final allowed = widget.isTemplate
        ? permissions.hasPermission('manage_plan_templates')
        : permissions.hasPermission('manage_diet_plans');
    if (!allowed) {
      return const Scaffold(
        appBar: FitAppBar(title: 'Diet Plan Builder'),
        body: FitErrorState.noAccess(
          message: 'You do not have permission to access this feature.',
        ),
      );
    }
    final mealLibrary = permissions.hasPermission('manage_meal_library');
    final exchangeLists = permissions.hasPermission('manage_exchange_lists');
    final heading = widget.isTemplate
        ? (widget.title.isEmpty ? 'New template' : 'Edit template')
        : (widget.plan == null ? 'New diet plan' : 'Edit diet plan');
    final clientId = widget.clientId;
    final viewerId = widget.viewerId;
    // On-screen warnings from the client's intake. The server checks again
    // when the plan is saved, submitted or published.
    final intake = clientId == null || viewerId == null || widget.isTemplate
        ? null
        : ref.watch(
            clientIntakeProvider((clientId: clientId, viewerId: viewerId)),
          );
    final foodChecks = switch (intake) {
      AsyncData(:final value) => DayPlanFoodChecks(value),
      _ => null,
    };
    final unconfirmed = foodChecks != null && foodChecks.hasAllergies
        ? _unconfirmedFoodNames
        : const <String>[];
    return PlanEditorFrame(
      title: heading,
      actions: [
        IconButton(
          key: const Key('plan_builder_preview'),
          tooltip: 'Preview plan',
          onPressed: _saving ? null : _preview,
          icon: const Icon(Icons.visibility_outlined),
        ),
      ],
      client: clientId == null || viewerId == null
          ? null
          : (clientId: clientId, viewerId: viewerId),
      saving: _saving,
      error: _error,
      errorKey: const Key('plan_builder_error'),
      buttons: [
        OutlinedButton.icon(
          onPressed: _saving ? null : _preview,
          icon: const Icon(Icons.visibility_outlined),
          label: const Text('Preview'),
        ),
        FilledButton.icon(
          key: const Key('plan_builder_save'),
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: Text(
            _saving
                ? 'Saving…'
                : widget.isTemplate
                ? 'Save template'
                : 'Save draft',
          ),
        ),
      ],
      editor: (clientContext) => SingleChildScrollView(
        key: const Key('plan_builder_scroll'),
        padding: AppLayout.pagePadding,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.lg,
            children: [
              if (PlanChangesRequested.isNeeded(widget.plan))
                PlanChangesRequested(
                  plan: widget.plan,
                  revisionContext: widget.revisionContext,
                ),
              if (widget.sourceTemplateTitle case final source?)
                FitNotice(
                  key: const Key('plan_builder_template_notice'),
                  icon: Icons.content_copy_outlined,
                  message:
                      'Started from the template “$source”. This '
                      'plan is the client’s own copy: changes here '
                      'never change the template.',
                ),
              if (widget.isTemplate)
                const FitNotice(
                  icon: Icons.groups_outlined,
                  message:
                      'Templates are shared with every dietitian. '
                      'Do not include client names, contact '
                      'details or health information.',
                ),
              TextFormField(
                controller: _title,
                enabled: !_saving,
                maxLength: 120,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: widget.isTemplate ? 'Template name' : 'Plan title',
                  counterText: '',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? (widget.isTemplate
                          ? 'Enter a template name.'
                          : 'Enter a plan title.')
                    : null,
              ),
              TextFormField(
                controller: _description,
                enabled: !_saving,
                maxLength: widget.isTemplate ? 2000 : 10000,
                minLines: 2,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'General guidance (optional)',
                  counterText: '',
                ),
              ),
              ?clientContext,
              _DurationPicker(
                days: _dayCount,
                enabled: !_saving,
                onPreset: _setDuration,
                onCustom: _customDuration,
              ),
              if (intake case AsyncError())
                const FitNotice(
                  key: Key('plan_builder_checks_unavailable'),
                  tone: FitTone.warning,
                  message:
                      'Allergy and dietary restriction warnings '
                      'are unavailable because the client intake '
                      'could not be loaded. The server still '
                      'checks them when the plan is submitted.',
                ),
              if (unconfirmed.isNotEmpty)
                UnconfirmedTagsNotice(
                  key: const Key('plan_builder_tags_unconfirmed'),
                  retryKey: const Key('plan_builder_tags_retry'),
                  names: unconfirmed,
                  loading: _catalogueLoading,
                  failed: _catalogueFailed,
                  onRetry: _loadCatalogue,
                  allergiesOnly: true,
                ),
              DietPlanDaysEditor(
                key: _daysKey,
                initialDays: _initialDays,
                onManageAlternatives: exchangeLists
                    ? (food) => openFoodAlternativeManagement(
                        context,
                        foodId: food.id,
                        food: food,
                        client: clientId == null
                            ? null
                            : (
                                id: clientId,
                                name:
                                    widget.clientName ??
                                    widget.revisionContext?.clientName,
                              ),
                      )
                    : null,
                enabled: !_saving,
                planTools: true,
                allowManualFoods: !widget.isTemplate,
                foodChecks: foodChecks,
                conflictsFor: foodChecks == null
                    ? null
                    : (food) => _conflicts(foodChecks, food),
                conflictsConfirmed: _tagsConfirmed,
                newDayMealTitles: defaultPlanMealTitles,
                onDayCountChanged: (count) => setState(() => _dayCount = count),
                onInsertSavedMeal: mealLibrary
                    ? (planFoods) => pickSavedMealForPlan(context, planFoods)
                    : null,
                onSaveMealToLibrary: mealLibrary
                    ? (meal) => savePlanMealToLibrary(context, ref, meal)
                    : null,
                onSwapFood: exchangeLists
                    ? (meal, label, planFoods) => swapFoodFromExchangeList(
                        context,
                        meal,
                        label,
                        planFoods,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DurationPicker extends StatelessWidget {
  const _DurationPicker({
    required this.days,
    required this.enabled,
    required this.onPreset,
    required this.onCustom,
  });

  final int days;
  final bool enabled;
  final ValueChanged<int> onPreset;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final custom = !planDurationPresets.contains(days);
    return FitCard(
      key: const Key('plan_builder_duration'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            children: [
              const IconBadge(
                icon: Icons.date_range_outlined,
                size: AppSizes.badgeSmall,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  'Duration',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              StatusChip(
                key: const Key('plan_builder_day_count'),
                label: days == 1 ? '1 day' : '$days days',
              ),
            ],
          ),
          FitChoiceChips<int?>(
            label: 'Plan duration',
            // Null stands for a custom number of days.
            options: [...planDurationPresets, null],
            selected: custom ? null : days,
            labelOf: (preset) => preset != null
                ? '$preset days'
                : custom
                ? 'Custom ($days)'
                : 'Custom',
            keyOf: (preset) => Key('plan_duration_${preset ?? 'custom'}'),
            onSelected: enabled
                ? (preset) => preset == null ? onCustom() : onPreset(preset)
                : null,
          ),
          Text(
            'Each day is planned on its own. Use Duplicate day or Copy meals '
            'to repeat a day.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _CustomDurationDialog extends StatefulWidget {
  const _CustomDurationDialog({required this.initial});

  final int initial;

  @override
  State<_CustomDurationDialog> createState() => _CustomDurationDialogState();
}

class _CustomDurationDialogState extends State<_CustomDurationDialog> {
  late final _controller = TextEditingController(text: '${widget.initial}');
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(int.parse(_controller.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('plan_custom_duration_dialog'),
    title: const Text('Custom duration'),
    content: Form(
      key: _formKey,
      child: TextFormField(
        key: const Key('plan_custom_duration_field'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(
          labelText: 'Number of days',
          helperText: '1 to ${DietPlanDaysEditorState.maxDays} days',
        ),
        validator: (value) {
          final days = int.tryParse(value?.trim() ?? '');
          return days == null ||
                  days < 1 ||
                  days > DietPlanDaysEditorState.maxDays
              ? 'Enter 1 to ${DietPlanDaysEditorState.maxDays} days.'
              : null;
        },
        onFieldSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('plan_custom_duration_apply'),
        onPressed: _submit,
        child: const Text('Apply'),
      ),
    ],
  );
}

/// Read-only preview of the builder's content, as the plan will read.
class DietPlanPreviewPage extends StatelessWidget {
  const DietPlanPreviewPage({
    required this.title,
    required this.description,
    required this.days,
    this.isTemplate = false,
    super.key,
  });

  final String title;
  final String description;
  final List<DietPlanDay> days;
  final bool isTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final emptyMeals = [
      for (final (dayIndex, day) in days.indexed)
        for (final meal in day.meals)
          if (meal.foods.isEmpty) 'Day ${dayIndex + 1} · ${meal.title}',
    ];
    return Scaffold(
      appBar: FitAppBar(title: isTemplate ? 'Template preview' : 'Preview'),
      body: FitPageList(
        listKey: const Key('plan_preview_list'),
        children: [
          Text(
            title.isEmpty ? 'Untitled plan' : title,
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '${days.length == 1 ? '1 day' : '${days.length} days'} · '
            '${days.fold(0, (total, day) => total + day.meals.length)} meals',
            style: theme.textTheme.bodyMedium,
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(description),
          ],
          if (emptyMeals.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            FitNotice(
              key: const Key('plan_preview_empty_meals'),
              tone: FitTone.warning,
              icon: Icons.info_outline_rounded,
              message:
                  '${emptyMeals.length == 1 ? '1 meal has' : '${emptyMeals.length} meals have'} '
                  'no foods yet, for example ${emptyMeals.first}. '
                  'Add foods or remove empty meals before submitting.',
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          DietPlanDaysView(days: days, showFoodSource: true),
        ],
      ),
    );
  }
}
