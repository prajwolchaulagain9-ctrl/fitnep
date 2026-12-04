import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/nutrition/diet_plan_food.dart' as nutrition;
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../nutrition/widgets/diet_plan_editor.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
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
    // Food-portion plans keep their existing picker; the 15-day editor covers
    // structured plans and preserves any stored food portions.
    if (plan != null && plan['days'] == null && plan['food_items'] != null) {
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
    final requestId = plan == null ? newPackageRequestId() : null;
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
            if (plan != null) 'version': plan['version'] ?? 1,
            'request_id': ?requestId,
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
  }

  Future<void> _actOnPlan(Map<String, dynamic> plan, String action) async {
    String? reason;
    if (action == 'return') {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => const _PlanReturnDialog(),
      );
      if (!mounted || reason == null) return;
    }
    await _savePlan({
      'action': action,
      'version': plan['version'] ?? 1,
      'reason': ?reason,
    }, plan: plan);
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
      await _requestPlan(submission, plan: plan);
      if (mounted) {
        setState(_load);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Diet plan saved.')));
      }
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

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(routeSessionProvider).value?.role;
    final mayManage = AuthorizationService(role)
        .hasPermission('manage_diet_plans');
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.plansOnly ? 'Review diet plans' : 'Records and diet plans',
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: saving ? null : () => setState(_load),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (saving) const LinearProgressIndicator(),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Semantics(liveRegion: true, child: Text(error!)),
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
                return ListView(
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
                            'Diet plans',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        if (mayManage && plansError == null)
                          FilledButton(
                            onPressed: saving ? null : _editPlan,
                            child: const Text('Create plan'),
                          ),
                      ],
                    ),
                    if (plansError != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(plansError),
                      ),
                    if (plans.isEmpty && plansError == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text('No diet plans have been assigned.'),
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
                        const Text('No records in this category.'),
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
    final status = plan['status'] as String? ?? 'published';
    final description = plan['description'] as String? ?? '';
    final foods = nutrition.DietPlanFood.readList(plan['food_items']);
    final actions = switch ((role, status)) {
      (FitNepRole.dietitian, 'draft') => const {
        'edit': 'Edit plan',
        'submit': 'Submit for review',
      },
      (FitNepRole.dietitian, 'returned' || 'published') => const {
        'edit': 'Revise plan',
      },
      (FitNepRole.dietitian, 'approved') => {
        if (foods.isNotEmpty) 'edit': 'Revise plan',
        'publish': 'Publish plan',
      },
      (FitNepRole.admin, 'submitted') => const {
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
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  plan['title'] as String? ?? 'Diet plan',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  'Version ${plan['version'] ?? 1} • ${status[0].toUpperCase()}${status.substring(1)}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(description),
            ],
            if (foods.isNotEmpty) DietPlanPortions(foods: foods),
            if (plan['days'] case final days?)
              ExpansionTile(
                title: const Text('Meal schedule'),
                tilePadding: EdgeInsets.zero,
                children: [
                  DietPlanSchedule(
                    days: DietPlanDay.fromJson(days),
                    showAcknowledgements:
                        role == FitNepRole.admin ||
                        role == FitNepRole.dietitian,
                  ),
                ],
              ),
            if (plan['return_reason'] case final String reason) ...[
              const SizedBox(height: 8),
              Text('Changes requested: $reason'),
            ],
            if (actions.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in actions.entries)
                    if (entry.key == 'edit' || entry.key == 'return')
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
                      )
                    else
                      FilledButton.tonal(
                        onPressed: saving
                            ? null
                            : () => _actOnPlan(plan, entry.key),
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

class _PlanReturnDialog extends StatefulWidget {
  const _PlanReturnDialog();

  @override
  State<_PlanReturnDialog> createState() => _PlanReturnDialogState();
}

class _PlanReturnDialogState extends State<_PlanReturnDialog> {
  String reason = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Return for changes'),
    content: TextField(
      autofocus: true,
      maxLength: 500,
      maxLines: 3,
      decoration: const InputDecoration(labelText: 'Changes requested'),
      onChanged: (value) => setState(() => reason = value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: reason.isEmpty ? null : () => Navigator.pop(context, reason),
        child: const Text('Return plan'),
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
