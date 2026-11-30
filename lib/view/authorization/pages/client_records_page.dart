import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routes/route_access_gate.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;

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
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DietPlanEditor(
        plan: plan,
        foodsPath: '$clientPath/diet-plans/food-options',
        onSave: (submission) => _savePlan({
          ...submission,
          'draft': true,
          if (plan != null) 'version': plan['version'] ?? 1,
          if (plan == null)
            'request_id': _newPlanRequestId ??= newPackageRequestId(),
        }, plan: plan),
      ),
    );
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
    try {
      await _savePlan({
        'action': action,
        'version': plan['version'] ?? 1,
        'reason': ?reason,
      }, plan: plan);
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    }
  }

  Future<void> _savePlan(
    Map<String, dynamic> submission, {
    required Map<String, dynamic>? plan,
  }) async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await ref
          .read(authorizationRepositoryProvider)
          .request(
            '$clientPath/diet-plans${plan == null ? '' : '/${Uri.encodeComponent(plan['id'] as String)}'}',
            method: plan == null ? 'POST' : 'PATCH',
            data: submission,
          );
      if (mounted) {
        if (plan == null) _newPlanRequestId = null;
        setState(_load);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Diet plan saved.')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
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
              child: _PlanWarning(error!),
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
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            mayManage ? 'Meal Plan Management' : 'Diet plans',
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
                    for (final plan in plans) _planCard(plan, role),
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
    final status = plan['status'] as String? ?? 'published';
    final actions = switch ((role, status)) {
      (FitNepRole.dietitian, 'draft') => const {
        'edit': 'Edit plan',
        'submit': 'Submit for review',
      },
      (FitNepRole.dietitian, 'returned' || 'published') => const {
        'edit': 'Revise plan',
      },
      (FitNepRole.dietitian, 'approved') => const {'publish': 'Publish plan'},
      (FitNepRole.admin, 'submitted') => const {
        'return': 'Return for changes',
        'approve': 'Approve plan',
      },
      _ => const <String, String>{},
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              plan['title'] as String? ?? 'Diet plan',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              'Version ${plan['version'] ?? 1} • ${status[0].toUpperCase()}${status.substring(1)}',
            ),
            const SizedBox(height: 8),
            Text(plan['description'] as String? ?? ''),
            if (plan['foods'] case final List foods when foods.isNotEmpty)
              Text('Foods: ${foods.map((food) => food['name']).join(', ')}'),
            if (plan['return_reason'] case final String reason) ...[
              const SizedBox(height: 8),
              Text('Changes requested: $reason'),
            ],
            if (actions.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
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
  late final selectedFoods = <String, String>{
    for (final food in widget.plan?['foods'] as List? ?? [])
      food['id'] as String: food['name'] as String,
  };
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

  Future<void> _submit() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await widget.onSave({
        'title': title.text.trim(),
        'description': description.text.trim(),
        'food_ids': selectedFoods.keys.toList(),
      });
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        saving = false;
        warning = failure.toString();
      });
    }
  }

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
      if (!snapshot.hasData) return const LinearProgressIndicator();
      final available = {
        for (final food in snapshot.data!)
          if (!selectedFoods.containsKey(food['id']))
            food['id'] as String: food,
      };
      if (selectedFoods.length >= 50) return const Text('50 foods selected.');
      if (available.isEmpty) return const Text('No catalog foods to add.');
      return DropdownButton<String>(
        isExpanded: true,
        hint: const Text('Add food'),
        items: [
          for (final entry in available.entries)
            DropdownMenuItem(
              value: entry.key,
              child: Text(entry.value['name'] as String),
            ),
        ],
        onChanged: saving
            ? null
            : (id) {
                if (id == null) return;
                final food = available[id]!;
                final name = food['name'] as String;
                final conflicts = food['conflicts'] as List;
                setState(() {
                  warning = conflicts.isEmpty
                      ? null
                      : 'Allergy conflict detected: $name contains '
                            '${conflicts.join(', ')}. Food not added.';
                  if (conflicts.isEmpty) selectedFoods[id] = name;
                });
              },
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
    return AlertDialog(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.plan == null ? 'Create diet plan' : 'Edit diet plan'),
          if (warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _PlanWarning(warning!),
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
                  'Only foods added from the catalog are checked for allergies.',
                ),
                _foodPicker(),
                if (selectedFoods.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in selectedFoods.entries)
                        InputChip(
                          label: Text(entry.value),
                          deleteButtonTooltipMessage: 'Remove ${entry.value}',
                          onDeleted: saving
                              ? null
                              : () => setState(() {
                                  selectedFoods.remove(entry.key);
                                  warning = null;
                                }),
                        ),
                    ],
                  ),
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
          child: Text(saving ? 'Saving...' : 'Save plan'),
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
