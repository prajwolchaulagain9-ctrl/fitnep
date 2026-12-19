import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/account.dart' show AuthorizationFailure;
import '../../../model/authorization/assigned_client.dart';
import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/diet_plan_meals.dart';
import '../../../model/client/published_diet_plan.dart';
import '../../../model/nutrition/diet_plan_day.dart' as named;
import '../../../model/nutrition/diet_plan_food.dart' as nutrition;
import '../../shared/progress_timestamp.dart';
import '../../../model/nutrition/plan_template.dart';
import '../../routes/app_routes.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/authorization/published_diet_plan_cache.dart';
import '../../../repo/authorization/published_diet_plans.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart'
    show clientMeasurementHistoryProvider;
import '../../../viewmodel/client/meal_adherence_provider.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../nutrition/widgets/diet_plan_days_view.dart';
import '../../nutrition/pages/diet_plan_builder_page.dart';
import '../../nutrition/widgets/diet_plan_editor.dart';
import '../../nutrition/widgets/plan_start_chooser.dart';
import '../../nutrition/widgets/diet_plan_portions.dart';
import '../../nutrition/widgets/plan_changes_requested.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/client_plan_card.dart';
import '../widgets/client_progress_section.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/diet_plan_meal_widgets.dart';
import 'diet_plan_editor_page.dart';
import 'new_fifteen_day_plan_page.dart';
import '../../shared/status_badges.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../client/pages/progress_photo_history_page.dart';
import '../../client/widgets/client_bottom_navigation.dart';
import '../../client/widgets/client_plan_content.dart';
import '../../client/widgets/meal_photo_history_section.dart';
import '../../client/widgets/client_dashboard_cards.dart';
import '../../client/widgets/saved_plan_fallback.dart';
import '../../shared/top_back_button.dart';

class ClientRecordsPage extends ConsumerStatefulWidget {
  const ClientRecordsPage({
    required this.clientId,
    this.initialCategory,
    bool plansOnly = false,
    this.reviewPlanId,
    super.key,
  }) : plansOnly = plansOnly || reviewPlanId != null;
  final String clientId;
  final String? initialCategory;
  final bool plansOnly;

  /// Shows only this plan, for a reviewer who opened it from a notification.
  final String? reviewPlanId;
  @override
  ConsumerState<ClientRecordsPage> createState() => _ClientRecordsPageState();
}

class _ClientRecordsPageState extends ConsumerState<ClientRecordsPage> {
  static const categories = {
    'progress-summary': 'Progress summary',
    'nutrition-records': 'Nutrition records',
    'meal-photos': 'Meal photos',
    'progress-photos': 'Progress photos',
    'activity-data': 'Device activity',
    'weight-history': 'Measurement history',
  };

  /// Routine meal photos are for the client and assigned staff only; the
  /// server refuses dietitians and admins, so the category is hidden for them.
  static bool _showsMealPhotos(FitNepRole? role) =>
      role == FitNepRole.client || role == FitNepRole.staff;

  static bool _showsProgress(FitNepRole? role) =>
      role == FitNepRole.client || role == FitNepRole.dietitian;

  static Map<String, String> _categoriesFor(FitNepRole? role) => {
    for (final entry in categories.entries)
      if ((entry.key != 'progress-summary' || role == FitNepRole.dietitian) &&
          (entry.key != 'meal-photos' || _showsMealPhotos(role)) &&
          ((entry.key != 'progress-photos' && entry.key != 'weight-history') ||
              _showsProgress(role)))
        entry.key: entry.value,
  };

  late String category;
  late Future<_WorkspaceContents> contents;
  String? error;
  bool saving = false;
  bool _decidingOnPlan = false;
  bool _refreshing = false;
  late final AppLifecycleListener _lifecycle;
  late final Timer _refreshTimer;
  final _workspaceScroll = ScrollController();
  bool _recordsOpen = false;
  String? _existingSubmissionPlanId;
  String? _recentPlanId;
  String get clientPath => 'clients/${Uri.encodeComponent(widget.clientId)}';
  @override
  void initState() {
    super.initState();
    final requested = widget.initialCategory;
    final available = _categoriesFor(
      ref.read(routeSessionProvider).value?.role,
    );
    category = requested != null && available.containsKey(requested)
        ? requested
        : 'nutrition-records';
    _load();
    _lifecycle = AppLifecycleListener(onResume: _refreshVisible);
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refreshVisible();
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _refreshTimer.cancel();
    _workspaceScroll.dispose();
    super.dispose();
  }

  void _refreshVisible() {
    if (!saving && (ModalRoute.isCurrentOf(context) ?? true)) {
      unawaited(_refresh());
    }
  }

  void _toggleRecords() {
    setState(() {
      _recordsOpen = !_recordsOpen;
      if (_recordsOpen) _load();
    });
    if (_recordsOpen && _workspaceScroll.hasClients) {
      _workspaceScroll.jumpTo(0);
    }
  }

  void _load() {
    contents = _loadContents();
  }

  Future<_WorkspaceContents> _loadContents() async {
    final repo = ref.read(authorizationRepositoryProvider);
    final cache = ref.read(publishedDietPlanCacheProvider);
    final clientId = widget.clientId;
    final plansOnly = widget.plansOnly;
    final selectedCategory = category;
    final recordsOpen = _recordsOpen;
    final plansPath = '$clientPath/diet-plans';
    final recordsPath = selectedCategory == 'weight-history'
        ? '$clientPath/weight-history'
        : '$clientPath/records/$selectedCategory';
    final session = await ref.read(routeSessionProvider.future);
    final isClient = session?.role == FitNepRole.client;
    final (records, managedPlans, publishedPlans) = await (
      plansOnly ||
              (session?.role == FitNepRole.dietitian && !recordsOpen) ||
              selectedCategory == 'progress-summary' ||
              selectedCategory == 'meal-photos' ||
              selectedCategory == 'progress-photos'
          ? Future.value(
              const _WorkspaceSection<Map<String, dynamic>>([], null),
            )
          : _WorkspaceSection.load(repo.all(recordsPath, 'records')),
      isClient
          ? Future.value(
              const _WorkspaceSection<Map<String, dynamic>>([], null),
            )
          : _WorkspaceSection.load(repo.all(plansPath, 'plans')),
      isClient
          ? _WorkspaceSection.load(
              loadPublishedDietPlans(repo, clientId, cache: cache),
            )
          : Future.value(const _WorkspaceSection<PublishedDietPlan>([], null)),
    ).wait;
    return (
      records: records,
      managedPlans: managedPlans,
      publishedPlans: publishedPlans,
    );
  }

  void _invalidateOnboarding([String? clientId]) {
    final id = clientId ?? widget.clientId;
    ref.invalidate(clientOnboardingJourneyProvider(id));
    ref.invalidate(assignedOnboardingJourneyProvider(id));
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    _invalidateOnboarding();
    ref.invalidate(clientConsultationsProvider(widget.clientId));
    if (_recordsOpen && category == 'progress-summary') {
      ref.invalidate(clientMeasurementHistoryProvider(widget.clientId));
      ref.invalidate(clientMealAdherenceProvider(widget.clientId));
    }
    final viewerId = ref.read(routeSessionProvider).asData?.value?.uid;
    if (category == 'meal-photos' && viewerId != null) {
      ref.invalidate(
        mealPhotoHistoryControllerProvider((
          clientId: widget.clientId,
          viewerId: viewerId,
        )),
      );
    }
    setState(() {
      error = null;
      _load();
    });
    try {
      await contents;
    } catch (_) {
      // The page displays the load error.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _openMealPhoto(
    MealPhotoHistoryTarget target,
    String photoId,
  ) async {
    if (target.clientId == target.viewerId) {
      await context.push(AppRoutes.clientMealPhotoPreview(photoId));
      return;
    }
    await context.pushNamed(
      AppRoutes.assignedClientMealPhotoPreviewName,
      pathParameters: {'id': target.clientId, 'photoId': photoId},
    );
    if (mounted) ref.invalidate(mealPhotoHistoryControllerProvider(target));
  }

  Future<String?> _askRevisionReason() => showDialog<String>(
    context: context,
    builder: (context) => const _PlanReasonDialog(
      key: Key('revision_reason_dialog'),
      title: 'Why are you revising this plan?',
      label: 'Revision reason',
      actionLabel: 'Continue',
    ),
  );

  Future<void> _editPlan(Map<String, dynamic> selectedPlan) async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian) return;
    var plan = selectedPlan;
    var status = AssignedClientPlanStatus.fromApi(plan['status']);
    ReturnedPlanRevisionContext? revisionContext;
    if (status == AssignedClientPlanStatus.returned) {
      final repository = ref.read(authorizationRepositoryProvider);
      final planId = Uri.encodeComponent(plan['id'] as String);
      try {
        final result = await repository.request('diet-plans/$planId');
        if (!mounted) return;
        if (result['diet_plan'] case final Map<String, dynamic> detail) {
          plan = detail;
          status = AssignedClientPlanStatus.fromApi(plan['status']);
        }
      } on AuthorizationFailure catch (failure) {
        if (mounted) setState(() => error = failure.message);
        return;
      }
      if (status == AssignedClientPlanStatus.returned) {
        var clientName = plan['client_name'] as String?;
        if (clientName == null) {
          try {
            final profile = await repository.request('$clientPath/profile');
            if (profile['client'] case {'full_name': final String name}) {
              clientName = name;
            }
          } on AuthorizationFailure {
            // The client reference still identifies the plan.
          }
        }
        revisionContext = ReturnedPlanRevisionContext(
          clientId: widget.clientId,
          clientName: clientName,
        );
      }
    }
    if (!mounted) return;
    final requiresReason =
        status == AssignedClientPlanStatus.returned ||
        status == AssignedClientPlanStatus.approved ||
        status == AssignedClientPlanStatus.published ||
        (status == AssignedClientPlanStatus.draft &&
            plan['revision_reason'] == null &&
            (plan['return_reason'] != null || plan['published_at'] != null));
    final revisionReason = requiresReason ? await _askRevisionReason() : null;
    if (!mounted || (requiresReason && revisionReason == null)) return;
    // Stored 15-day structured plans keep their dedicated editor.
    if (plan['days'] != null &&
        !named.DietPlanDay.isCatalogueDays(plan['days'])) {
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => DietPlanEditorPage(
            clientId: widget.clientId,
            viewerId: viewer.uid,
            plan: plan,
            revisionContext: revisionContext,
            onSave: (submission) => _requestPlan({
              ...submission,
              'draft': true,
              'version': plan['version'] ?? 1,
              'revision_reason': ?revisionReason,
            }, plan: plan),
          ),
        ),
      );
      if (saved != true || !mounted) return;
      _invalidateOnboarding();
      setState(() {
        error = null;
        _load();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Draft saved.')));
      return;
    }
    // Day-wise plans open the Diet Plan Builder. Plans saved as a flat food
    // list keep the portion editor (a plan keeps one layout for its life).
    if (named.DietPlanDay.isCatalogueDays(plan['days'])) {
      await _openPlanBuilder(
        plan: plan,
        revisionReason: revisionReason,
        revisionContext: revisionContext,
      );
      return;
    }
    if (plan['food_items'] != null) {
      await _editNutritionPlan(
        plan: plan,
        revisionReason: revisionReason,
        revisionContext: revisionContext,
      );
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DietPlanEditor(
        plan: plan,
        foodsPath: '$clientPath/diet-plans/food-options',
        // A refused save keeps the editor open with its written reasons.
        onSave: (submission) async {
          final failure = await _savePlan(
            {
              ...submission,
              'draft': true,
              'revision': plan['revision'],
              'revision_reason': ?revisionReason,
            },
            plan: plan,
            showPageError: false,
          );
          if (failure != null) throw AuthorizationFailure(failure);
        },
      ),
    );
  }

  Future<void> _editNutritionPlan({
    Map<String, dynamic>? plan,
    String? revisionReason,
    ReturnedPlanRevisionContext? revisionContext,
  }) async {
    final viewer = ref.read(routeSessionProvider).value;
    if (saving || viewer == null || viewer.role != FitNepRole.dietitian) return;
    final requestId = plan == null ? newPackageRequestId() : null;
    await showDialog<bool>(
      context: context,
      builder: (_) => DietPlanEditor(
        clientId: widget.clientId,
        viewerId: viewer.uid,
        plan: plan,
        revisionContext: revisionContext,
        onSave: (submission) => _savePlan(
          {
            ...submission,
            'draft': true,
            if (!submission.containsKey('days'))
              'food_items': submission['food_items'] ?? const [],
            if (plan != null) 'version': plan['version'] ?? 1,
            'request_id': ?requestId,
            'revision_reason': ?revisionReason,
          },
          plan: plan,
          showPageError: false,
        ),
      ),
    );
  }

  /// Starts a new plan: blank or from a shared template. Both open the same
  /// Diet Plan Builder and save a draft through the existing workflow.
  Future<void> _startNewPlan() async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian || saving) {
      return;
    }
    final start = await choosePlanStart(
      context,
      templatesAllowed: AuthorizationService(viewer.role)
          .hasPermission('manage_plan_templates'),
    );
    if (start == null || !mounted) return;
    await _openPlanBuilder(template: start.template);
  }

  Future<void> _openPlanBuilder({
    Map<String, dynamic>? plan,
    PlanTemplate? template,
    String? revisionReason,
    ReturnedPlanRevisionContext? revisionContext,
  }) async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian) return;
    // One request ID per new draft, so a retried save never makes a second
    // plan.
    final requestId = plan == null ? newPackageRequestId() : null;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanBuilderPage(
          clientId: widget.clientId,
          viewerId: viewer.uid,
          plan: plan,
          revisionContext: revisionContext,
          title: plan?['title'] as String? ?? template?.title ?? '',
          description:
              plan?['description'] as String? ?? template?.description ?? '',
          initialDays: plan != null
              ? named.DietPlanDay.readList(plan['days'])
              : template?.days,
          sourceTemplateTitle: template?.title,
          onSave: (result) {
            final acknowledgements = planFoodAcknowledgements(result.days);
            return _savePlan(
              {
                'title': result.title,
                'description': result.description,
                'days': [for (final day in result.days) day.toJson()],
                if (acknowledgements.isNotEmpty)
                  'food_acknowledgements': acknowledgements,
                'draft': true,
                if (plan != null) 'version': plan['version'] ?? 1,
                'request_id': ?requestId,
                'revision_reason': ?revisionReason,
              },
              plan: plan,
              showPageError: false,
            );
          },
        ),
      ),
    );
    if (saved == true && mounted) _invalidateOnboarding();
  }

  Future<void> _openFifteenDayWorkspace() async {
    final viewer = ref.read(routeSessionProvider).value;
    if (viewer == null || viewer.role != FitNepRole.dietitian || saving) {
      return;
    }
    final requestId = newPackageRequestId();
    final savedClientId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => NewFifteenDayPlanPage(
          initialClientId: widget.clientId,
          viewerId: viewer.uid,
          recentPlanId: _recentPlanId,
          onSave: (clientId, submission) => _requestPlan(
            {
              ...submission,
              'draft': true,
              if (!submission.containsKey('days'))
                'food_items': submission['food_items'] ?? const [],
              'request_id': requestId,
            },
            plan: null,
            clientId: clientId,
          ),
        ),
      ),
    );
    if (savedClientId == null || !mounted) return;
    if (savedClientId != widget.clientId) {
      context.pushReplacementNamed(
        AppRoutes.assignedClientRecordsName,
        pathParameters: {'id': savedClientId},
      );
    } else {
      setState(() {
        error = null;
        _load();
      });
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Draft saved.')));
  }

  /// Opens a decision dialog. Repeated taps open only one, so they can never
  /// send more than one request.
  Future<T?> _askOnce<T>(Widget dialog) async {
    if (_decidingOnPlan) return null;
    _decidingOnPlan = true;
    try {
      final answer = await showDialog<T>(
        context: context,
        builder: (_) => dialog,
      );
      return mounted ? answer : null;
    } finally {
      _decidingOnPlan = false;
    }
  }

  Future<void> _actOnPlan(Map<String, dynamic> plan, String action) async {
    if (saving) return;
    String? reason;
    if (action == 'return') {
      reason = await _askOnce<String>(
        const _PlanReasonDialog(
          title: 'Return for changes',
          label: 'Changes requested',
          actionLabel: 'Return plan',
        ),
      );
      if (reason == null) return;
    }
    if (action == 'publish') {
      final confirmed = await _askOnce<bool>(
        _PublishPlanDialog(
          planTitle: plan['title'] as String? ?? 'Diet plan',
          version: '${plan['version'] ?? 1}',
          approves:
              plan['status'] == AssignedClientPlanStatus.submitted.apiValue,
        ),
      );
      if (confirmed != true) return;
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
      if (mounted) {
        setState(
          () => error = friendlyErrorMessage(
            failure,
            action: 'update the diet plan',
          ),
        );
      }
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
      if (plan == null) _rememberCreatedPlan(response, widget.clientId);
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
      }
      if (refreshList) setState(_load);
      if (!mounted) return null;
      _invalidateOnboarding();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(switch (submission['action']) {
            'return' => 'Diet plan returned to the dietitian.',
            'publish' => 'Diet plan published to the client.',
            _ => 'Diet plan saved.',
          }),
        ),
      );
    } on AuthorizationFailure catch (failure) {
      final message = friendlyErrorMessage(
        failure,
        action: 'save the diet plan',
      );
      if (mounted && showPageError) setState(() => error = message);
      if (submission['action'] == 'submit' && plan != null && mounted) {
        await _reconcileSubmission(plan, failure);
      }
      return message;
    } catch (failure) {
      final message = friendlyErrorMessage(
        failure,
        action: 'save the diet plan',
      );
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
    String? clientId,
  }) async {
    final targetId = clientId ?? widget.clientId;
    final path = 'clients/${Uri.encodeComponent(targetId)}';
    final planPath = plan == null
        ? ''
        : '/${Uri.encodeComponent(plan['id'] as String)}';
    final response = await ref
        .read(authorizationRepositoryProvider)
        .request(
          '$path/diet-plans$planPath',
          method: plan == null ? 'POST' : 'PATCH',
          data: submission,
        );
    if (!mounted) return;
    if (plan == null) _rememberCreatedPlan(response, targetId);
    _invalidateOnboarding(targetId);
  }

  void _rememberCreatedPlan(Map<String, dynamic> response, String clientId) {
    if (response['plan'] case {'id': final String id} when id.isNotEmpty) {
      if (clientId == widget.clientId) _recentPlanId = id;
      return;
    }
    throw const AuthorizationFailure(
      'Could not confirm the new plan was saved. Check the plan list before retrying.',
    );
  }

  Future<void> _replacePlan(Map<String, dynamic> plan) async {
    final refreshedContents = contents.then(
      (sections) => (
        records: sections.records,
        managedPlans: _WorkspaceSection([
          for (final item in sections.managedPlans.items)
            item['id'] == plan['id'] ? plan : item,
        ], sections.managedPlans.error),
        publishedPlans: sections.publishedPlans,
      ),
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
    final theme = Theme.of(context);
    final viewer = ref.watch(routeSessionProvider).value;
    final role = viewer?.role;
    final availableCategories = _categoriesFor(role);
    final categoryAvailable = availableCategories.containsKey(category);
    final photoTarget = viewer == null
        ? null
        : (clientId: widget.clientId, viewerId: viewer.uid);
    final isClient = role == FitNepRole.client;
    final canToggleRecords = !widget.plansOnly && role == FitNepRole.dietitian;
    final showRecordsFirst = canToggleRecords && _recordsOpen;
    final mayManage = AuthorizationService(role)
        .hasPermission('manage_diet_plans');
    final mayManageConsultations = AuthorizationService(role)
        .hasPermission('manage_consultations');
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          isClient
              ? ClientTab.plan.label
              : widget.reviewPlanId != null
              ? 'Review diet plan'
              : widget.plansOnly
              ? 'Diet plans'
              : 'Records and diet plans',
        ),
        actions: [
          if (canToggleRecords)
            IconButton(
              tooltip: _recordsOpen ? 'Hide records' : 'Show records',
              isSelected: _recordsOpen,
              onPressed: _toggleRecords,
              icon: const Icon(Icons.folder_outlined),
              selectedIcon: const Icon(Icons.folder_open_outlined),
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: saving ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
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
                  return FitErrorState(
                    title: 'Could not load diet plans',
                    message: friendlyErrorMessage(
                      snapshot.error,
                      action: 'load your records and diet plans',
                    ),
                    onRetry: _refresh,
                  );
                }
                if (!snapshot.hasData) {
                  return const FitLoadingState(label: 'Loading diet plans');
                }
                final sections = snapshot.data!;
                final records = sections.records.items;
                final recordsError = sections.records.error;
                final reviewPlanId = widget.reviewPlanId;
                final managedPlans = [
                  for (final plan in sections.managedPlans.items)
                    if (reviewPlanId == null || plan['id'] == reviewPlanId)
                      plan,
                ];
                final publishedPlans = sections.publishedPlans.items;
                final plansError = isClient
                    ? sections.publishedPlans.error
                    : sections.managedPlans.error;
                final hasPlans = isClient
                    ? publishedPlans.isNotEmpty
                    : managedPlans.isNotEmpty;
                final recordsSection = <Widget>[
                  if (!widget.plansOnly &&
                      (!canToggleRecords || showRecordsFirst)) ...[
                    if (!showRecordsFirst) const SizedBox(height: 24),
                    Text(
                      'Records',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: categoryAvailable ? category : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Record category',
                      ),
                      items: [
                        for (final entry in availableCategories.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              entry.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null && value != category) {
                          setState(() {
                            category = value;
                            _load();
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    if (!categoryAvailable)
                      const Text('This record category is unavailable.')
                    else if (category == 'progress-summary')
                      ClientProgressSection(clientId: widget.clientId)
                    else if (category == 'meal-photos') ...[
                      if (photoTarget != null && _showsMealPhotos(role))
                        MealPhotoHistorySection(
                          target: photoTarget,
                          onOpenPhoto: (photoId) =>
                              _openMealPhoto(photoTarget, photoId),
                        ),
                    ] else if (category == 'progress-photos') ...[
                      if (photoTarget != null && _showsProgress(role))
                        OutlinedButton.icon(
                          onPressed: () => ProgressPhotoHistoryPage.open(
                            context,
                            photoTarget,
                          ),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('View photo history'),
                        ),
                    ] else if (snapshot.connectionState ==
                        ConnectionState.waiting)
                      const FitLoadingState(label: 'Loading records')
                    else ...[
                      if (recordsError != null) Text(recordsError),
                      if (records.isEmpty && recordsError == null)
                        Text(
                          'No entries yet for ${categories[category]!.toLowerCase()}.',
                        ),
                      for (final record in records)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FitCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 4,
                              children: [
                                Text(
                                  _recordedAt(record['recorded_at']),
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                for (final entry
                                    in (record['details'] as Map).entries)
                                  Text(switch ((category, entry.key)) {
                                    ('weight-history', 'height_cm') =>
                                      'Height: ${entry.value} cm',
                                    ('weight-history', 'weight_kg') =>
                                      'Weight: ${entry.value} kg',
                                    _ =>
                                      '${entry.key.toString().replaceAll('_', ' ')}: ${entry.value}',
                                  }),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ];
                final workspace = RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    controller: canToggleRecords ? _workspaceScroll : null,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: isClient
                        ? ClientPlanContent.padding
                        : EdgeInsets.fromLTRB(
                            16,
                            16,
                            16,
                            16 + MediaQuery.paddingOf(context).bottom,
                          ),
                    children: [
                      if (showRecordsFirst) ...[
                        ...recordsSection,
                        const SizedBox(height: 24),
                      ],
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
                                  : _openFifteenDayWorkspace,
                              child: const Text(NewFifteenDayPlanPage.title),
                            ),
                            FilledButton.icon(
                              key: const Key('records_new_diet_plan'),
                              onPressed: saving ? null : _startNewPlan,
                              icon: const Icon(Icons.add),
                              label: const Text('New diet plan'),
                            ),
                          ],
                        ],
                      ),
                      // Today's meals and meal photos (the Meals page), the
                      // same link the saved-plan view shows offline.
                      if (isClient)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: ClientMealsShortcut(
                            key: const Key('client_plan_meals_link'),
                            onTap: () => context.push(AppRoutes.clientMeals),
                          ),
                        ),
                      if (plansError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: isClient || reviewPlanId != null
                              ? FitCard(
                                  padding: EdgeInsets.zero,
                                  child: FitErrorState(
                                    title: 'Could not load diet plans',
                                    message: plansError,
                                    onRetry: _refresh,
                                  ),
                                )
                              : Text(plansError),
                        ),
                      if (!widget.plansOnly && mayManageConsultations)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 16),
                          child: ConsultationCard(
                            clientId: widget.clientId,
                            manage: true,
                            assigned: true,
                            compact: true,
                          ),
                        ),
                      if (!widget.plansOnly &&
                          (role == FitNepRole.staff ||
                              (!hasPlans &&
                                  plansError == null &&
                                  (isClient || role == FitNepRole.dietitian))))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: ClientOnboardingProgressCard(
                            autoRefresh: false,
                            clientId: widget.clientId,
                            compact: true,
                            assigned: !isClient,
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
                      if (!hasPlans && plansError == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: FitCard(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const IconBadge(
                                  icon: Icons.restaurant_menu_rounded,
                                  tone: FitTone.neutral,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: isClient
                                      ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          spacing: 4,
                                          children: [
                                            Text(
                                              'No published diet plans yet.',
                                              style:
                                                  theme.textTheme.titleMedium,
                                            ),
                                            Text(
                                              'Your plan will appear here after your consultation, once the FitNep team publishes it.',
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color: theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        )
                                      : Text(
                                          reviewPlanId == null
                                              ? 'No diet plans have been assigned.'
                                              : 'This plan is no longer available to review.',
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (hasPlans)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [
                              if (isClient) ...[
                                const PlanReadyHero(),
                                for (final plan in publishedPlans)
                                  ClientPlanCard(
                                    key: ValueKey(plan.id),
                                    plan: plan,
                                  ),
                              ] else
                                for (final plan in managedPlans)
                                  _planCard(plan, role),
                            ],
                          ),
                        ),
                      if (!canToggleRecords) ...recordsSection,
                    ],
                  ),
                );
                if (!isClient) return workspace;
                final planContent = ClientPlanContent(child: workspace);
                return canShowSavedPlan(sections.publishedPlans.failure)
                    ? SavedPlanFallback(
                        embedded: true,
                        onReconnect: _refresh,
                        child: planContent,
                      )
                    : planContent;
              },
            ),
          ),
        ],
      ),
    );
  }

  /// A record's time as a readable local date, or the stored text if it is
  /// not a valid timestamp.
  String _recordedAt(Object? value) {
    final text = value is String ? value : '';
    final date = DateTime.tryParse(text);
    if (date == null) return text.isEmpty ? 'Date not recorded' : text;
    return category == 'weight-history'
        ? formatProgressTimestamp(context, date)
        : DateFormat.yMMMd().add_jm().format(date.toLocal());
  }

  Widget _planCard(Map<String, dynamic> plan, FitNepRole? role) {
    final theme = Theme.of(context);
    final status = AssignedClientPlanStatus.fromApi(
      plan['status'] ?? 'published',
    );
    final statusLabel = plan['publication_locked'] == true
        ? AssignedClientPlanStatus.locked.label
        : status.label;
    final description = plan['description'] as String? ?? '';
    final portions = nutrition.DietPlanFood.readList(plan['food_items']);
    final hasCatalogueDays = named.DietPlanDay.isCatalogueDays(plan['days']);
    final structuredDays = plan['days'] == null || hasCatalogueDays
        ? const <DietPlanDay>[]
        : DietPlanDay.fromJson(plan['days']);
    final days = dietPlanDaySummaries(plan);
    final canOpenDetails =
        widget.reviewPlanId == null &&
        (role == FitNepRole.dietitian || role == FitNepRole.staff);
    final submitted =
        role == FitNepRole.dietitian &&
        status == AssignedClientPlanStatus.submitted;
    final submittedAt = submitted && plan['submitted_at'] is String
        ? DateTime.tryParse(plan['submitted_at'] as String)
        : null;
    final canDiscuss =
        AuthorizationService(role).hasPermission('discuss_diet_plans') &&
        (status == AssignedClientPlanStatus.draft ||
            status == AssignedClientPlanStatus.submitted ||
            status == AssignedClientPlanStatus.returned ||
            status == AssignedClientPlanStatus.approved);
    final actions = switch ((role, status)) {
      (FitNepRole.dietitian, AssignedClientPlanStatus.draft) => const {
        'edit': 'Edit plan',
        'submit': 'Submit for review',
      },
      (
        FitNepRole.dietitian,
        AssignedClientPlanStatus.returned ||
            AssignedClientPlanStatus.approved ||
            AssignedClientPlanStatus.published,
      ) =>
        const {'edit': 'Revise plan'},
      (FitNepRole.staff, AssignedClientPlanStatus.submitted) => const {
        'return': 'Return for changes',
        'publish': 'Approve and publish',
      },
      // Approved before staff could publish in one step.
      (FitNepRole.staff, AssignedClientPlanStatus.approved) => const {
        'publish': 'Publish plan',
      },
      _ => const <String, String>{},
    };
    return FitCard(
      key: ValueKey(plan['id']),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.restaurant_menu_rounded, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  plan['title'] as String? ?? 'Diet plan',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (canDiscuss)
                IconButton(
                  tooltip: 'Discuss plan',
                  visualDensity: VisualDensity.compact,
                  onPressed: saving
                      ? null
                      : () => context.pushNamed(
                          AppRoutes.planCommentsName,
                          pathParameters: {'id': plan['id'] as String},
                        ),
                  icon: const Icon(Icons.forum_outlined),
                ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusChip(
              label:
                  status == AssignedClientPlanStatus.draft ||
                      status == AssignedClientPlanStatus.unavailable
                  ? statusLabel
                  : 'Version ${plan['version'] ?? 1} • $statusLabel',
              tone: planStatusTone(
                status,
                publicationLocked: plan['publication_locked'] == true,
              ),
            ),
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
          if (portions.isNotEmpty) DietPlanPortions(foods: portions),
          if (hasCatalogueDays)
            DietPlanDaysView(
              days: named.DietPlanDay.readList(plan['days']),
              showFoodSource: role != FitNepRole.client,
            ),
          if (structuredDays.isNotEmpty)
            ExpansionTile(
              title: const Text('15-day meal schedule'),
              tilePadding: EdgeInsets.zero,
              children: [
                DietPlanSchedule(
                  days: structuredDays,
                  showAcknowledgements:
                      role == FitNepRole.staff ||
                      role == FitNepRole.admin ||
                      role == FitNepRole.dietitian,
                ),
              ],
            ),
          if (days.isNotEmpty)
            ExpansionTile(
              title: const Text('Meal schedule'),
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final day in days.entries)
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
          if (widget.reviewPlanId != null && actions.isEmpty)
            const Text('This plan is not waiting for review.'),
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
                for (final MapEntry(key: action, value: label)
                    in actions.entries)
                  switch (action) {
                    'publish' => FilledButton(
                      onPressed: saving ? null : () => _actOnPlan(plan, action),
                      child: Text(label),
                    ),
                    'return' => OutlinedButton(
                      onPressed: saving ? null : () => _actOnPlan(plan, action),
                      child: Text(label),
                    ),
                    _ => TextButton(
                      onPressed: saving
                          ? null
                          : () => action == 'edit'
                                ? _editPlan(plan)
                                : _actOnPlan(plan, action),
                      child: Text(label),
                    ),
                  },
              ],
            ),
        ],
      ),
    );
  }
}

// A second tap while the dialog closes must not also close the page.
void _closeDialog<T>(BuildContext context, [T? answer]) {
  if (ModalRoute.of(context)?.isCurrent ?? false) {
    Navigator.pop(context, answer);
  }
}

class _PublishPlanDialog extends StatelessWidget {
  const _PublishPlanDialog({
    required this.planTitle,
    required this.version,
    required this.approves,
  });
  final String planTitle;
  final String version;

  /// False for a plan that was already approved and only needs publishing.
  final bool approves;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('publish_plan_dialog'),
    scrollable: true,
    title: Text(
      approves ? 'Approve and publish this plan?' : 'Publish this plan?',
    ),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Text(planTitle, style: Theme.of(context).textTheme.titleMedium),
        Text('Version $version'),
        const Text(
          'The client will be able to see this plan, and today becomes Day 1.',
        ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('publish_plan_cancel'),
        onPressed: () => _closeDialog(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('publish_plan_confirm'),
        onPressed: () => _closeDialog(context, true),
        child: const Text('Publish'),
      ),
    ],
  );
}

class _PlanReasonDialog extends StatefulWidget {
  const _PlanReasonDialog({
    super.key,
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
    scrollable: true,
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
        onPressed: () => _closeDialog<String>(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: reason.isEmpty ? null : () => _closeDialog(context, reason),
        child: Text(widget.actionLabel),
      ),
    ],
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

  /// Foods whose saved acknowledgement was cleared with their last use or
  /// with its conflict. The server still holds it, so saving waits for a new
  /// reason if they need one again.
  final clearedAcknowledgements = <String>{};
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

  Future<List<Map<String, dynamic>>> _loadFoodOptions() async {
    final foods = await ref
        .read(authorizationRepositoryProvider)
        .all(widget.foodsPath, 'foods');
    if (mounted) _clearEndedAcknowledgements(foods);
    return foods;
  }

  /// Clears acknowledgements of a conflict the server no longer reports, so
  /// one that returns needs a new reason. Foods missing from the list are
  /// unknown and keep theirs.
  void _clearEndedAcknowledgements(List<Map<String, dynamic>> foods) {
    final options = {for (final food in foods) food['id']: food};
    bool ended(String id, Map acknowledgement) {
      final food = options[id];
      if (food == null) return false;
      bool missing(String accepted, String current) {
        final tags = food[current] as List? ?? const [];
        return (acknowledgement[accepted] as List? ?? const []).any(
          (tag) => !tags.contains(tag),
        );
      }

      return missing('allergens', 'conflicts') ||
          missing('restrictions', 'restriction_conflicts');
    }

    pendingAcknowledgements.removeWhere(ended);
    savedAcknowledgements.removeWhere((id, acknowledgement) {
      if (!ended(id, acknowledgement)) return false;
      clearedAcknowledgements.add(id);
      return true;
    });
  }

  void _removeFood(Set<String> foods, String id) => setState(() {
    foods.remove(id);
    _clearUnusedAcknowledgements();
    warning = null;
  });

  Set<String> get _usedFoods => {...unscheduledFoods, ..._ingredients};

  void _clearUnusedAcknowledgements() {
    final used = _usedFoods;
    pendingAcknowledgements.removeWhere((id, _) => !used.contains(id));
    savedAcknowledgements.removeWhere((id, _) {
      if (used.contains(id)) return false;
      clearedAcknowledgements.add(id);
      return true;
    });
  }

  /// Names of foods that were added back and still need a new reason.
  Future<List<String>> _foodsNeedingReason() async {
    final ids = _usedFoods
        .where(clearedAcknowledgements.contains)
        .where((id) => !pendingAcknowledgements.containsKey(id))
        .toSet();
    if (ids.isEmpty) return const [];
    return [
      for (final food in await foodOptions)
        if (ids.contains(food['id']) &&
            ((food['conflicts'] as List).isNotEmpty ||
                (food['restriction_conflicts'] as List? ?? []).isNotEmpty))
          food['name'] as String,
    ];
  }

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
      final needReason = await _foodsNeedingReason();
      if (!mounted) return;
      if (needReason.isNotEmpty) {
        setState(() {
          saving = false;
          warning =
              'Write a new reason before saving: ${needReason.join(', ')}. '
              'A food that was removed and added back, or whose warning '
              'changed, needs a new acknowledgement.';
        });
        return;
      }
      final foodIds = _usedFoods;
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
        warning = friendlyErrorMessage(failure, action: 'save the meal');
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
                      _clearUnusedAcknowledgements();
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
            Expanded(
              child: _PlanWarning(
                friendlyErrorMessage(
                  snapshot.error,
                  action: 'load the food list',
                ),
              ),
            ),
            TextButton(
              onPressed: saving
                  ? null
                  : () => setState(() => foodOptions = _loadFoodOptions()),
              child: const Text('Try again'),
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
                if (PlanChangesRequested.isNeeded(widget.plan)) ...[
                  PlanChangesRequested(plan: widget.plan),
                  const SizedBox(height: 12),
                ],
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

typedef _WorkspaceContents = ({
  _WorkspaceSection<Map<String, dynamic>> records,
  _WorkspaceSection<Map<String, dynamic>> managedPlans,
  _WorkspaceSection<PublishedDietPlan> publishedPlans,
});

class _WorkspaceSection<T> {
  const _WorkspaceSection(this.items, this.error, [this.failure]);
  final List<T> items;
  final String? error;
  final Object? failure;
  static Future<_WorkspaceSection<T>> load<T>(Future<List<T>> request) async {
    try {
      return _WorkspaceSection(await request, null);
    } catch (error) {
      return _WorkspaceSection(
        const [],
        friendlyErrorMessage(error, action: 'load this section'),
        error,
      );
    }
  }
}
