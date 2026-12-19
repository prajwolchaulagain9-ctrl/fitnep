import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authorization/diet_plan_creation.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../nutrition/pages/diet_plan_builder_page.dart';
import '../../nutrition/widgets/plan_start_chooser.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/diet_plan_client_context.dart';
import '../widgets/fifteen_day_weight_history.dart';

class NewFifteenDayPlanPage extends ConsumerStatefulWidget {
  static const title = 'Previous Plans';

  const NewFifteenDayPlanPage({
    required this.initialClientId,
    required this.viewerId,
    required this.onSave,
    this.recentPlanId,
    super.key,
  });

  final String initialClientId;
  final String viewerId;
  final String? recentPlanId;
  final Future<void> Function(String clientId, Map<String, dynamic> plan)
  onSave;

  @override
  ConsumerState<NewFifteenDayPlanPage> createState() =>
      _NewFifteenDayPlanPageState();
}

class _NewFifteenDayPlanPageState extends ConsumerState<NewFifteenDayPlanPage> {
  String? _selectedClientId;
  late final AppLifecycleListener _lifecycle;

  String get _clientId => _selectedClientId ?? widget.initialClientId;
  FutureProvider<List<Map<String, dynamic>>> get _history =>
      fifteenDayPlanHistoryProvider((
        clientId: _clientId,
        viewerId: widget.viewerId,
        recentPlanId: _clientId == widget.initialClientId
            ? widget.recentPlanId
            : null,
      ));

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (ModalRoute.isCurrentOf(context) == true) ref.invalidate(_history);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Starts a new draft for the chosen client in the Diet Plan Builder,
  /// blank or from a shared template, like "New diet plan" on the records
  /// page. The builder checks foods against this client's intake.
  Future<void> _openEditor(String clientId) async {
    final start = await choosePlanStart(
      context,
      templatesAllowed: AuthorizationService(FitNepRole.dietitian)
          .hasPermission('manage_plan_templates'),
    );
    if (start == null || !mounted) return;
    final template = start.template;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanBuilderPage(
          clientId: clientId,
          viewerId: widget.viewerId,
          title: template?.title ?? '',
          description: template?.description ?? '',
          initialDays: template?.days,
          sourceTemplateTitle: template?.title,
          onSave: (result) async {
            final acknowledgements = planFoodAcknowledgements(result.days);
            try {
              await widget.onSave(clientId, {
                'title': result.title,
                'description': result.description,
                'days': [for (final day in result.days) day.toJson()],
                if (acknowledgements.isNotEmpty)
                  'food_acknowledgements': acknowledgements,
              });
              return null;
            } catch (error) {
              return friendlyErrorMessage(error, action: 'save the diet plan');
            }
          },
        ),
      ),
    );
    if (mounted && saved == true) Navigator.of(context).pop(clientId);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider).value;
    if (session?.uid != widget.viewerId ||
        session?.role != FitNepRole.dietitian) {
      return const Scaffold(
        body: Center(
          child: Text('You do not have permission to create diet plans.'),
        ),
      );
    }
    final clients = dietPlanClientsProvider(widget.viewerId);
    return Scaffold(
      appBar: AppBar(title: const Text(NewFifteenDayPlanPage.title)),
      body: SafeArea(
        top: false,
        child: ref
            .watch(clients)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => Center(
                child: _retry(
                  'Could not load assigned clients.',
                  () => ref.invalidate(clients),
                ),
              ),
              data: _buildClients,
            ),
      ),
    );
  }

  Widget _buildClients(List<AssignedClient> clients) {
    if (clients.isEmpty) {
      return const Center(child: Text('You have no assigned clients.'));
    }
    final selected = clients
        .where((client) => client.id == _clientId)
        .firstOrNull;
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              key: ValueKey(selected?.id),
              initialValue: selected?.id,
              isExpanded: true,
              itemHeight: null,
              decoration: const InputDecoration(
                labelText: 'Assigned client',
                prefixIcon: Icon(Icons.person_outline),
              ),
              selectedItemBuilder: (_) => [
                for (final client in clients)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      client.fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              items: [
                for (final client in clients)
                  DropdownMenuItem(
                    value: client.id,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(client.fullName),
                          Text(client.email, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ),
              ],
              onChanged: (id) => setState(() => _selectedClientId = id),
            ),
            if (selected != null) ...[
              const SizedBox(height: 6),
              Text(selected.email, style: theme.textTheme.bodySmall),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _openEditor(selected.id),
                icon: const Icon(Icons.edit_calendar_outlined),
                label: const Text('Continue to editor'),
              ),
              const SizedBox(height: 24),
              _buildHistory(),
              const SizedBox(height: 16),
              _buildReview(selected.id),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildReview(String clientId) {
    return Column(
      key: ValueKey('review-$clientId'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const SectionHeader(title: 'Client review'),
        DietPlanClientContext(
          clientId: clientId,
          viewerId: widget.viewerId,
          collapsible: true,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => context.pushNamed(
              AppRoutes.dietitianIntakeHistoryName,
              pathParameters: {'id': clientId},
            ),
            icon: const Icon(Icons.history),
            label: const Text('View intake history'),
          ),
        ),
        Card.filled(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            title: const Text('Weight history'),
            leading: const Icon(Icons.monitor_weight_outlined),
            shape: const Border(),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [FifteenDayWeightHistory(clientId: clientId)],
          ),
        ),
      ],
    );
  }

  Widget _buildHistory() {
    final history = _history;
    final plansState = ref.watch(history);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          children: [
            const Expanded(child: SectionHeader(title: 'Plan history')),
            IconButton(
              tooltip: 'Refresh plan history',
              onPressed: plansState.isLoading
                  ? null
                  : () => ref.invalidate(history),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        plansState.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => _retry(
            'Could not load previous plans.',
            () => ref.invalidate(history),
          ),
          data: _planTiles,
        ),
      ],
    );
  }

  Widget _planTiles(List<Map<String, dynamic>> plans) {
    if (plans.isEmpty) return const Text('No plans for this client yet.');
    final active = plans.where(isVisiblePublishedPlan).firstOrNull;
    return Column(
      spacing: 8,
      children: [
        for (final plan in plans)
          Card(
            child: ListTile(
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(plan['title'] as String? ?? 'Diet plan'),
              subtitle: Text(_historyCaption(plan, active: plan == active)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.pushNamed(
                AppRoutes.dietPlanDetailsName,
                pathParameters: {'id': plan['id'] as String},
              ),
            ),
          ),
      ],
    );
  }

  String _historyCaption(Map<String, dynamic> plan, {required bool active}) {
    final status = plan['publication_locked'] == true
        ? AssignedClientPlanStatus.locked
        : AssignedClientPlanStatus.fromApi(plan['status']);
    final date = dietPlanHistoryDate(plan);
    return [
      if (active) 'Active plan' else status.label,
      if (date != null) DateFormat.yMMMd().format(nepalWallClock(date)),
    ].join(' · ');
  }

  Widget _retry(String message, VoidCallback onRetry) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(message),
      TextButton(onPressed: onRetry, child: const Text('Try again')),
    ],
  );
}
