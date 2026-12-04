import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/account.dart' show AuthorizationFailure;
import '../../../model/authorization/assigned_client.dart';
import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_meals.dart';
import '../../../model/nutrition/diet_plan_day.dart' as catalog;
import '../../../model/nutrition/diet_plan_food.dart' as nutrition;
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/widgets/diet_plan_editor.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/diet_plan_meals.dart';
import 'diet_plan_editor_page.dart';

class ClientRecordsPage extends ConsumerStatefulWidget {
  const ClientRecordsPage({
    required this.clientId,
    this.plansOnly = false,
    super.key,
  });
  final String clientId;
  final bool plansOnly;
  @override
  ConsumerState<ClientRecordsPage> createState() => _ClientRecordsPageState();
}

class _ClientRecordsPageState extends ConsumerState<ClientRecordsPage> {
  static const categories = {
    'nutrition-records': 'Nutrition records',
    'meal-photos': 'Meal photos',
    'progress-photos': 'Progress photos',
    'activity-data': 'Device activity',
    'weight-history': 'Weight history',
  };
  String category = 'nutrition-records';
  late Future<List<_WorkspaceSection>> contents;
  String? error;
  bool saving = false;
  String? _newPlanRequestId;
  String? _existingSubmissionPlanId;
  String get clientPath => 'clients/${Uri.encodeComponent(widget.clientId)}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final repo = ref.read(authorizationRepositoryProvider);
    contents = Future.wait([
      if (widget.plansOnly)
        Future.value(const _WorkspaceSection([], null))
      else
        _WorkspaceSection.load(
          repo.all(
            category == 'weight-history'
                ? '$clientPath/weight-history'
                : '$clientPath/records/$category',
            'records',
          ),
        ),
      _WorkspaceSection.load(repo.all('$clientPath/diet-plans', 'plans')),
    ]);
  }

  Future<void> _editPlan([Map<String, dynamic>? plan]) async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian) return;
    // Stored 15-day structured plans keep their dedicated editor.
    if (plan != null && _structuredDays(plan['days'])) {
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => DietPlanEditorPage(
            clientId: widget.clientId,
            viewerId: viewer.uid,
            plan: plan,
            onSave: (submission) => _requestPlan({
              ...submission,
              'draft': true,
              'version': plan['version'] ?? 1,
            }, plan: plan),
          ),
        ),
      );
      if (saved != true || !mounted) return;
      setState(() {
        error = null;
        _load();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Draft saved.')));
      return;
    }
    // Catalogue plans keep the shared editor, which covers day-wise meals and
    // flat food portions.
    if (plan != null &&
        (plan['food_items'] != null || plan['days'] != null)) {
      await showDialog<void>(
        context: context,
        builder: (_) => DietPlanEditor(
          plan: plan,
          onSave: (submission) => _savePlan(
            {...submission, 'draft': true, 'version': plan['version'] ?? 1},
            plan: plan,
            showPageError: false,
          ),
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DietPlanEditor(
        plan: plan,
        foodsPath: '$clientPath/diet-plans/food-options',
        onSave: (submission) => _savePlan({
          ...submission,
          'draft': true,
          if (plan != null) 'revision': plan['revision'],
          if (plan == null)
            'request_id': _newPlanRequestId ??= newPackageRequestId(),
        }, plan: plan),
      ),
    );
  }

  Future<void> _createStructuredPlan() async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian || saving) {
      return;
    }
    final requestId = newPackageRequestId();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanEditorPage(
          clientId: widget.clientId,
          viewerId: viewer.uid,
          onSave: (submission) => _requestPlan({
            ...submission,
            'draft': true,
            'request_id': requestId,
          }, plan: null),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() {
      error = null;
      _load();
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Draft saved.')));
  }

  Future<void> _actOnPlan(Map<String, dynamic> plan, String action) async {
    if (saving) return;
    String? reason;
    if (action == 'return') {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => const _PlanReasonDialog(
          title: 'Return for changes',
          label: 'Changes requested',
          actionLabel: 'Return plan',
        ),
      );
      if (!mounted || reason == null) return;
    }
    try {
      await _savePlan({
        'action': action,
        if (plan['days'] != null || plan['food_items'] != null)
          'version': plan['version'] ?? 1
        else
          'revision': plan['revision'],
        'reason': ?reason,
      }, plan: plan);
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    }
  }

  Future<String?> _savePlan(
    Map<String, dynamic> submission, {
    required Map<String, dynamic>? plan,
    bool showPageError = true,
  }) async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final response = await ref
          .read(authorizationRepositoryProvider)
          .request(
            '$clientPath/diet-plans${plan == null ? '' : '/${Uri.encodeComponent(plan['id'] as String)}'}',
            method: plan == null ? 'POST' : 'PATCH',
            data: submission,
          );
      if (!mounted) return null;
      var refreshList = true;
      if (submission['action'] == 'submit') {
        final saved = response['plan'];
        if (saved is! Map<String, dynamic> ||
            saved['id'] != plan?['id'] ||
            saved['status'] != AssignedClientPlanStatus.submitted.apiValue) {
          throw const AuthorizationFailure(
            'Could not confirm the submission. Refresh the plan before trying again.',
          );
        }
        if (_existingSubmissionPlanId == saved['id']) {
          _existingSubmissionPlanId = null;
        }
        await _replacePlan(saved);
        refreshList = false;
      } else {
        if (plan == null) _newPlanRequestId = null;
      }
      // Every plan action is a real workflow event, so derived onboarding
      // stages refresh without manual updates.
      ref.invalidate(clientOnboardingJourneyProvider(widget.clientId));
      ref.invalidate(assignedOnboardingJourneyProvider(widget.clientId));
      if (refreshList) setState(_load);
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            submission['action'] == 'publish'
                ? 'Diet plan published.'
                : 'Diet plan saved.',
          ),
        ),
      );
    } on AuthorizationFailure catch (failure) {
      final message = failure.toString();
      if (mounted && showPageError) setState(() => error = message);
      if (submission['action'] == 'submit' && plan != null && mounted) {
        await _reconcileSubmission(plan, failure);
      }
      return message;
    } catch (failure) {
      final message = failure.toString();
      if (mounted && showPageError) setState(() => error = message);
      return message;
    } finally {
      if (mounted) setState(() => saving = false);
    }
    return null;
  }

  Future<void> _requestPlan(
    Map<String, dynamic> submission, {
    required Map<String, dynamic>? plan,
  }) async {
    final planPath = plan == null
        ? ''
        : '/${Uri.encodeComponent(plan['id'] as String)}';
    await ref
        .read(authorizationRepositoryProvider)
        .request(
          '$clientPath/diet-plans$planPath',
          method: plan == null ? 'POST' : 'PATCH',
          data: submission,
        );
  }

  Future<void> _replacePlan(Map<String, dynamic> plan) async {
    final refreshedContents = contents.then(
      (sections) => [
        sections[0],
        _WorkspaceSection([
          for (final item in sections[1].items)
            item['id'] == plan['id'] ? plan : item,
        ], sections[1].error),
      ],
    );
    setState(() {
      contents = refreshedContents;
    });
    await refreshedContents;
  }

  Future<void> _reconcileSubmission(
    Map<String, dynamic> attemptedPlan,
    AuthorizationFailure failure,
  ) async {
    final planId = attemptedPlan['id'] as String;
    Map<String, dynamic>? current;
    try {
      final result = await ref
          .read(authorizationRepositoryProvider)
          .request('diet-plans/${Uri.encodeComponent(planId)}');
      if (result['diet_plan'] case final Map<String, dynamic> plan
          when plan['id'] == planId &&
              plan['revision'] is int &&
              plan['status'] is String) {
        current = plan;
      }
    } catch (_) {
      current = null;
    }
    if (!mounted) return;
    if (current == null) {
      final message =
          '${failure.message} Could not verify the current plan status. Use Refresh to check it again.';
      if (failure is PlanAlreadySubmittedFailure) {
        _existingSubmissionPlanId = planId;
        error = message;
        await _replacePlan({
          ...attemptedPlan,
          'status': AssignedClientPlanStatus.unavailable.apiValue,
        });
      } else {
        setState(() => error = message);
      }
      return;
    }
    final submitted =
        current['status'] == AssignedClientPlanStatus.submitted.apiValue;
    if (submitted) _existingSubmissionPlanId = planId;
    error = submitted
        ? const PlanAlreadySubmittedFailure().message
        : failure.message;
    await _replacePlan(current);
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(routeSessionProvider).value?.role;
    final isClient = role == FitNepRole.client;
    final mayManage = AuthorizationService(role)
        .hasPermission('manage_diet_plans');
    final mayManageConsultations = AuthorizationService(role)
        .hasPermission('manage_consultations');
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.plansOnly ? 'Review diet plans' : 'Records and diet plans',
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: saving
                ? null
                : () => setState(() {
                    error = null;
                    _load();
                  }),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (saving)
            const LinearProgressIndicator(semanticsLabel: 'Saving diet plan'),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 150),
                child: SingleChildScrollView(child: _PlanWarning(error!)),
              ),
            ),
          Expanded(
            child: FutureBuilder(
              future: contents,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(snapshot.error.toString()),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final records = snapshot.data![0].items,
                    plans = snapshot.data![1].items;
                final recordsError = snapshot.data![0].error,
                    plansError = snapshot.data![1].error;
                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(
                      clientOnboardingJourneyProvider(widget.clientId),
                    );
                    ref.invalidate(
                      assignedOnboardingJourneyProvider(widget.clientId),
                    );
                    ref.invalidate(
                      clientConsultationsProvider(widget.clientId),
                    );
                    setState(_load);
                    try {
                      await contents;
                    } catch (_) {
                      // The page renders the load error below.
                    }
                  },
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              mayManage
                                  ? 'Meal Plan Management'
                                  : isClient
                                  ? 'Published diet plans'
                                  : 'Diet plans',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          if (mayManage && plansError == null) ...[
                            OutlinedButton(
                              onPressed: saving
                                  ? null
                                  : _createStructuredPlan,
                              child: const Text('New 15-day plan'),
                            ),
                            FilledButton(
                              onPressed: saving ? null : _editPlan,
                              child: const Text('Create plan'),
                            ),
                          ],
                        ],
                      ),
                      if (mayManageConsultations)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 16),
                          child: ConsultationCard(
                            clientId: widget.clientId,
                            manage: true,
                            assigned: true,
                            compact: true,
                          ),
                        ),
                      if (plansError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(plansError),
                        ),
                      // Staff monitor onboarding through the read-only, assigned
                      // progress view regardless of whether a plan exists.
                      if (role == FitNepRole.staff)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 8),
                          child: ClientOnboardingProgressCard(
                            clientId: widget.clientId,
                            compact: true,
                            assigned: true,
                          ),
                        ),
                      if (plans.isEmpty &&
                          plansError == null &&
                          (role == FitNepRole.client ||
                              role == FitNepRole.dietitian))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: ClientOnboardingProgressCard(
                            clientId: widget.clientId,
                            compact: true,
                            assigned: role != FitNepRole.client,
                            onOpenIntake: switch (role) {
                              FitNepRole.client => () => context.pushNamed(
                                AppRoutes.intakeEditorName,
                              ),
                              FitNepRole.dietitian => () => context.pushNamed(
                                AppRoutes.dietitianClientIntakeName,
                                pathParameters: {'id': widget.clientId},
                              ),
                              _ => null,
                            },
                          ),
                        ),
                      if (plans.isEmpty && plansError == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            isClient
                                ? 'No published diet plans yet. Your plan will appear here once your dietitian publishes it.'
                                : 'No diet plans have been assigned.',
                          ),
                        ),
                      if (plans.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [
                              for (final plan in plans) _planCard(plan, role),
                            ],
                          ),
                        ),
                      if (!widget.plansOnly) ...[
                        const SizedBox(height: 24),
                        DropdownButtonFormField<String>(
                          initialValue: category,
                          decoration: const InputDecoration(
                            labelText: 'Record category',
                          ),
                          items: [
                            for (final entry in categories.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() {
                                category = value;
                                _load();
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                        if (recordsError != null) Text(recordsError),
                        if (records.isEmpty && recordsError == null)
                          Text(
                            'No entries yet for '
                            '${categories[category]!.toLowerCase()}.',
                          ),
                        for (final record in records)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(record['recorded_at'] as String),
                                  for (final entry
                                      in (record['details'] as Map).entries)
                                    Text(
                                      '${entry.key.toString().replaceAll('_', ' ')}: ${entry.value}',
                                    ),
                                  if (category.endsWith('photos'))
                                    _ProtectedPhoto(
                                      path:
                                          '$clientPath/records/$category/${Uri.encodeComponent(record['id'] as String)}/photo',
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _planCard(Map<String, dynamic> plan, FitNepRole? role) {
    final theme = Theme.of(context);
    final status = AssignedClientPlanStatus.fromApi(
      plan['status'] ?? 'published',
    );
    final description = plan['description'] as String? ?? '';
    final portions = nutrition.DietPlanFood.readList(plan['food_items']);
    final structuredDays = _structuredDays(plan['days'])
        ? DietPlanDay.fromJson(plan['days'])
        : const <DietPlanDay>[];
    final catalogDays = _catalogDays(plan['days'])
        ? catalog.DietPlanDay.readList(plan['days'])
        : const <catalog.DietPlanDay>[];
    final mealDays = dietPlanDaySummaries(plan);
    final canOpenDetails = role == FitNepRole.dietitian;
    final submitted =
        canOpenDetails && status == AssignedClientPlanStatus.submitted;
    final submittedAt = submitted && plan['submitted_at'] is String
        ? DateTime.tryParse(plan['submitted_at'] as String)
        : null;
    final actions = switch ((role, status)) {
      (FitNepRole.dietitian, AssignedClientPlanStatus.draft) => const {
        'edit': 'Edit plan',
        'submit': 'Submit for review',
      },
      (
        FitNepRole.dietitian,
        AssignedClientPlanStatus.returned || AssignedClientPlanStatus.published,
      ) =>
        const {'edit': 'Revise plan'},
      (FitNepRole.dietitian, AssignedClientPlanStatus.approved) => const {
        'edit': 'Revise plan',
        'publish': 'Publish plan',
      },
      (FitNepRole.admin, AssignedClientPlanStatus.submitted) => const {
        'return': 'Return for changes',
        'approve': 'Approve plan',
      },
      _ => const <String, String>{},
    };
    return Card(
      key: ValueKey(plan['id']),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              plan['title'] as String? ?? 'Diet plan',
              style: theme.textTheme.titleMedium,
            ),
            Text(
              status == AssignedClientPlanStatus.draft ||
                      status == AssignedClientPlanStatus.unavailable
                  ? status.label
                  : 'Version ${plan['version'] ?? 1} • ${status.label}',
              style: theme.textTheme.bodySmall,
            ),
            if (submitted) ...[
              if (_existingSubmissionPlanId != plan['id'])
                Semantics(
                  liveRegion: true,
                  child: Text(
                    'Diet Plan Successfully Submitted for Staff Review.',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              if (submittedAt != null)
                Text(
                  'Submitted on ${DateFormat.yMMMMd().add_jm().format(submittedAt.toLocal())}',
                ),
              const Text('Read only while under review.'),
            ],
            const SizedBox(height: 8),
            Text(description),
            if (catalogDays.isNotEmpty)
              DietPlanDaysView(days: catalogDays),
            if (portions.isNotEmpty) DietPlanPortions(foods: portions),
            if (structuredDays.isNotEmpty)
              ExpansionTile(
                title: const Text('15-day meal schedule'),
                tilePadding: EdgeInsets.zero,
                children: [
                  DietPlanSchedule(
                    days: structuredDays,
                    showAcknowledgements:
                        role == FitNepRole.admin ||
                        role == FitNepRole.dietitian,
                  ),
                ],
              ),
            if (mealDays.isNotEmpty)
              ExpansionTile(
                title: const Text('Meal schedule'),
                tilePadding: EdgeInsets.zero,
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final day in mealDays.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Day ${day.key}'),
                      subtitle: Text(day.value),
                    ),
                ],
              ),
            if (plan['foods'] case final List foods when foods.isNotEmpty) ...[
              Text('Foods: ${foods.map((food) => food['name']).join(', ')}'),
              for (final food in foods)
                if (food['acknowledgement'] case final Map acknowledgement)
                  Text(
                    'Food warning acknowledged: ${food['name']} '
                    '(${[...(acknowledgement['allergens'] as List), ...?(acknowledgement['restrictions'] as List?)].join(', ')})',
                  ),
            ],
            if (plan['return_reason'] case final String reason) ...[
              const SizedBox(height: 8),
              Text('Changes requested: $reason'),
            ],
            if (canOpenDetails || actions.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (canOpenDetails)
                    TextButton(
                      onPressed: saving
                          ? null
                          : () async {
                              await context.pushNamed(
                                AppRoutes.dietPlanDetailsName,
                                pathParameters: {'id': plan['id'] as String},
                              );
                              if (mounted) setState(_load);
                            },
                      child: const Text('View plan details'),
                    ),
                  for (final entry in actions.entries)
                    TextButton(
                      onPressed: saving
                          ? null
                          : () {
                              if (entry.key == 'edit') {
                                _editPlan(plan);
                              } else {
                                _actOnPlan(plan, entry.key);
                              }
                            },
                      child: Text(entry.value),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PlanReasonDialog extends StatefulWidget {
  const _PlanReasonDialog({
    required this.title,
    required this.label,
    required this.actionLabel,
  });
  final String title;
  final String label;
  final String actionLabel;

  @override
  State<_PlanReasonDialog> createState() => _PlanReasonDialogState();
}

class _PlanReasonDialogState extends State<_PlanReasonDialog> {
  String reason = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      autofocus: true,
      maxLength: 500,
      maxLines: 3,
      decoration: InputDecoration(labelText: widget.label),
      onChanged: (value) => setState(() => reason = value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: reason.isEmpty ? null : () => Navigator.pop(context, reason),
        child: Text(widget.actionLabel),
      ),
    ],
  );
}

class _ProtectedPhoto extends ConsumerStatefulWidget {
  const _ProtectedPhoto({required this.path});
  final String path;
  @override
  ConsumerState<_ProtectedPhoto> createState() => _ProtectedPhotoState();
}

class _ProtectedPhotoState extends ConsumerState<_ProtectedPhoto> {
  late Future<Response<List<int>>> photo;
  @override
  void initState() {
    super.initState();
    photo = ref
        .read(authorizationRepositoryProvider)
        .dio
        .get<List<int>>(
          widget.path,
          options: Options(responseType: ResponseType.bytes),
        );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: photo,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Text(
          'This photo could not be loaded. Check your permission and connection.',
        );
      }
      if (!snapshot.hasData) {
        return const Padding(
          padding: EdgeInsets.all(12),
          child: CircularProgressIndicator(),
        );
      }
      return Image.memory(
        Uint8List.fromList(snapshot.data!.data!),
        height: 220,
        fit: BoxFit.contain,
      );
    },
  );
}

class _DietPlanEditor extends ConsumerStatefulWidget {
  const _DietPlanEditor({
    this.plan,
    required this.foodsPath,
    required this.onSave,
  });
  final Map<String, dynamic>? plan;
  final String foodsPath;
  final Future<void> Function(Map<String, dynamic>) onSave;
  @override
  ConsumerState<_DietPlanEditor> createState() => _DietPlanEditorState();
}

class _DietPlanEditorState extends ConsumerState<_DietPlanEditor> {
  final formKey = GlobalKey<FormState>();
  late Future<List<Map<String, dynamic>>> foodOptions = _loadFoodOptions();
  final pendingAcknowledgements = <String, Map<String, dynamic>>{};
  late final savedAcknowledgements = <String, Map>{
    for (final food in widget.plan?['foods'] as List? ?? [])
      if (food['acknowledgement'] case final Map acknowledgement)
        food['id'] as String: acknowledgement,
  };
  late final foodNames = <String, String>{
    for (final food in widget.plan?['foods'] as List? ?? [])
      food['id'] as String: food['name'] as String,
  };
  late final days = dietPlanMeals(widget.plan?['meal_days']);
  late final unscheduledFoods = foodNames.keys.toSet()..removeAll(_ingredients);
  int dayIndex = 0;
  int mealIndex = 0;
  List<Set<String>> get dayMeals => days[dayIndex];
  Set<String> get mealFoods =>
      dayMeals.isEmpty ? const {} : dayMeals[mealIndex];
  Iterable<String> get _ingredients =>
      days.expand((meals) => meals.expand((ingredients) => ingredients));
  bool saving = false;
  String? warning;
  late final title = TextEditingController(
    text: widget.plan?['title'] as String?,
  );
  late final description = TextEditingController(
    text: widget.plan?['description'] as String?,
  );

  Future<List<Map<String, dynamic>>> _loadFoodOptions() =>
      ref.read(authorizationRepositoryProvider).all(widget.foodsPath, 'foods');

  void _removeFood(Set<String> foods, String id) => setState(() {
    foods.remove(id);
    warning = null;
  });

  Future<void> _acknowledge(
    String id,
    List<String> allergens,
    List<String> restrictions,
  ) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _PlanReasonDialog(
        title: 'Acknowledge food warning',
        label: 'Reason for keeping this food (required)',
        actionLabel: 'Confirm acknowledgement',
      ),
    );
    if (!mounted || reason == null) return;
    setState(() {
      pendingAcknowledgements[id] = {
        'food_id': id,
        'allergens': allergens,
        if (restrictions.isNotEmpty) 'restrictions': restrictions,
        'reason': reason,
      };
      warning = null;
    });
  }

  Widget _foodConflict(
    String id,
    Map<String, dynamic> food,
    Set<String> ingredients,
  ) {
    final allergens = (food['conflicts'] as List).cast<String>();
    final restrictions = (food['restriction_conflicts'] as List? ?? [])
        .cast<String>();
    if (allergens.isEmpty && restrictions.isEmpty) {
      return const SizedBox.shrink();
    }
    final saved = savedAcknowledgements[id];
    final pending = pendingAcknowledgements[id];
    final acknowledged =
        pending ??
        (saved?['dietitian_id'] == ref.read(routeSessionProvider).value?.uid
            ? saved
            : null);
    bool matches(List<String> tags, List? accepted) =>
        tags.length == (accepted?.length ?? 0) &&
        tags.every((tag) => accepted!.contains(tag));
    if (acknowledged != null &&
        matches(allergens, acknowledged['allergens'] as List?) &&
        matches(restrictions, acknowledged['restrictions'] as List?)) {
      final note = pending != null
          ? 'Acknowledgement will be recorded when you save the draft.'
          : 'Food warning acknowledged.';
      return Text('${foodNames[id]}: $note');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (allergens.isNotEmpty)
          _PlanWarning(
            'Allergy conflict detected: ${foodNames[id]} contains ${allergens.join(', ')}.',
          ),
        if (restrictions.isNotEmpty)
          _PlanWarning(
            'Dietary restriction conflict: ${foodNames[id]} conflicts with ${restrictions.join(', ')}.',
          ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: saving ? null : () => _removeFood(ingredients, id),
              child: const Text('Remove Food'),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () => _acknowledge(id, allergens, restrictions),
              child: const Text('Acknowledge'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _submit() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      final foodIds = {...unscheduledFoods, ..._ingredients};
      final acknowledgements = pendingAcknowledgements.entries
          .where((entry) => foodIds.contains(entry.key))
          .map((entry) => entry.value)
          .toList();
      await widget.onSave({
        'title': title.text.trim(),
        'description': description.text.trim(),
        'food_ids': unscheduledFoods.toList(),
        'meal_days': [
          for (final meals in days)
            {
              'meals': [
                for (final ingredients in meals)
                  if (ingredients.isNotEmpty)
                    {'food_ids': ingredients.toList()},
              ],
            },
        ],
        if (acknowledgements.isNotEmpty)
          'food_acknowledgements': acknowledgements,
      });
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        saving = false;
        warning = failure.toString();
        foodOptions = _loadFoodOptions();
      });
    }
  }

  Widget _mealSelector() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('15-day meal schedule'),
      DropdownButton<int>(
        isExpanded: true,
        value: dayIndex,
        items: [
          for (final (index, meals) in days.indexed)
            DropdownMenuItem(
              value: index,
              child: Text(
                'Day ${index + 1} (${meals.where((meal) => meal.isNotEmpty).length} meals)',
              ),
            ),
        ],
        onChanged: saving
            ? null
            : (index) => setState(() {
                dayIndex = index!;
                mealIndex = 0;
              }),
      ),
      if (dayMeals.isNotEmpty)
        DropdownButton<int>(
          isExpanded: true,
          value: mealIndex,
          items: [
            for (final (index, meal) in dayMeals.indexed)
              DropdownMenuItem(
                value: index,
                child: Text(
                  'Meal ${index + 1}${meal.isEmpty ? ' (empty)' : ''}',
                ),
              ),
          ],
          onChanged: saving
              ? null
              : (index) => setState(() => mealIndex = index!),
        )
      else
        const Text('Add an ingredient to start Meal 1.'),
      if (dayMeals.isNotEmpty)
        Wrap(
          children: [
            TextButton(
              onPressed: saving || dayMeals.any((meal) => meal.isEmpty)
                  ? null
                  : () => setState(() {
                      dayMeals.add(<String>{});
                      mealIndex = dayMeals.length - 1;
                    }),
              child: const Text('Add meal'),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () => setState(() {
                      dayMeals.removeAt(mealIndex);
                      mealIndex = 0;
                      warning = null;
                    }),
              child: const Text('Remove meal'),
            ),
          ],
        ),
    ],
  );

  Widget _foodChips(Set<String> ingredients) => Wrap(
    spacing: 8,
    children: [
      for (final id in ingredients)
        InputChip(
          label: Text(foodNames[id] ?? id),
          deleteButtonTooltipMessage: 'Remove ${foodNames[id] ?? id}',
          onDeleted: saving ? null : () => _removeFood(ingredients, id),
        ),
    ],
  );

  Widget _foodPicker() => FutureBuilder(
    future: foodOptions,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Row(
          children: [
            Expanded(child: _PlanWarning(snapshot.error.toString())),
            TextButton(
              onPressed: saving
                  ? null
                  : () => setState(() => foodOptions = _loadFoodOptions()),
              child: const Text('Retry'),
            ),
          ],
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const LinearProgressIndicator();
      }
      final options = {
        for (final food in snapshot.data!) food['id'] as String: food,
      };
      final used = {...unscheduledFoods, ..._ingredients};
      final available = options.keys.where(
        (id) =>
            !mealFoods.contains(id) && (used.length < 50 || used.contains(id)),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (used.length >= 50)
            const Text('50 different foods selected. You can reuse them.'),
          if (available.isEmpty)
            const Text('No catalog foods to add.')
          else
            DropdownButton<String>(
              isExpanded: true,
              hint: const Text('Add ingredient'),
              items: [
                for (final id in available)
                  DropdownMenuItem(
                    value: id,
                    child: Text(options[id]!['name'] as String),
                  ),
              ],
              onChanged: saving
                  ? null
                  : (id) {
                      if (id == null) return;
                      setState(() {
                        if (dayMeals.isEmpty) dayMeals.add(<String>{});
                        mealFoods.add(id);
                        unscheduledFoods.remove(id);
                        foodNames[id] = options[id]!['name'] as String;
                        warning = null;
                      });
                    },
            ),
          for (final id in mealFoods)
            if (options[id] case final food?)
              _foodConflict(id, food, mealFoods),
          if (unscheduledFoods.isNotEmpty) ...[
            const Text('Unscheduled foods (assign to a meal or remove)'),
            for (final id in unscheduledFoods)
              if (options[id] case final food?)
                _foodConflict(id, food, unscheduledFoods),
          ],
        ],
      );
    },
  );

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthorizationService(ref.watch(routeSessionProvider).value?.role)
        .hasPermission('manage_diet_plans')) {
      return const AlertDialog(
        title: Text('Access denied'),
        content: Text('You do not have permission to access this feature.'),
      );
    }
    final isRevision = widget.plan != null && widget.plan!['status'] != 'draft';
    return AlertDialog(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (widget.plan) {
            null => 'Create diet plan',
            _ when isRevision => 'Revise diet plan',
            _ => 'Edit diet plan',
          }),
          if (warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 100),
                child: SingleChildScrollView(child: _PlanWarning(warning!)),
              ),
            ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isRevision)
                  const Text(
                    'Your changes are saved as a draft. Saved versions stay unchanged.',
                  ),
                TextFormField(
                  controller: title,
                  enabled: !saving,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'Plan title'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a plan title.'
                      : null,
                ),
                TextFormField(
                  controller: description,
                  enabled: !saving,
                  maxLength: 10000,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(labelText: 'Plan notes'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter the diet plan.'
                      : null,
                ),
                const Text(
                  'Only catalog foods are checked for allergy and dietary restriction conflicts.',
                ),
                _mealSelector(),
                _foodPicker(),
                _foodChips(unscheduledFoods),
                _foodChips(mealFoods),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : _submit,
          child: Text(saving ? 'Saving...' : 'Save draft'),
        ),
      ],
    );
  }
}

class _PlanWarning extends StatelessWidget {
  const _PlanWarning(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.error),
    ),
  );
}


bool _structuredDays(Object? value) =>
    value is List &&
    value.any(
      (day) =>
          day is Map &&
          day['meals'] is List &&
          (day['meals'] as List).any(
            (meal) => meal is Map && meal['foods'] is List,
          ),
    );

bool _catalogDays(Object? value) =>
    value is List &&
    value.any(
      (day) =>
          day is Map &&
          day['meals'] is List &&
          (day['meals'] as List).any(
            (meal) => meal is Map && meal['items'] is List,
          ),
    );

class _WorkspaceSection {
  const _WorkspaceSection(this.items, this.error);
  final List<Map<String, dynamic>> items;
  final String? error;
  static Future<_WorkspaceSection> load(
    Future<List<Map<String, dynamic>>> request,
  ) async {
    try {
      return _WorkspaceSection(await request, null);
    } catch (error) {
      return _WorkspaceSection(const [], error.toString());
    }
  }
}
