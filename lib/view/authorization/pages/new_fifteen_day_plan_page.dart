import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../viewmodel/authorization/diet_plan_creation.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import 'diet_plan_editor_page.dart';

class NewFifteenDayPlanPage extends ConsumerStatefulWidget {
  const NewFifteenDayPlanPage({
    required this.initialClientId,
    required this.viewerId,
    required this.onSave,
    super.key,
  });

  final String initialClientId;
  final String viewerId;
  final Future<void> Function(String clientId, Map<String, dynamic> plan)
  onSave;

  @override
  ConsumerState<NewFifteenDayPlanPage> createState() =>
      _NewFifteenDayPlanPageState();
}

class _NewFifteenDayPlanPageState extends ConsumerState<NewFifteenDayPlanPage> {
  String? _selectedClientId;

  Future<void> _openEditor(String clientId) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => DietPlanEditorPage(
          clientId: clientId,
          viewerId: widget.viewerId,
          onSave: (plan) => widget.onSave(clientId, plan),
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
      appBar: AppBar(title: const Text('New 15-day plan')),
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
    final candidate = _selectedClientId ?? widget.initialClientId;
    final selected = clients
        .where((client) => client.id == candidate)
        .firstOrNull;
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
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
              Text('Previous 15-day plans', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              _buildHistory(selected.id),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHistory(String clientId) {
    final history = fifteenDayPlanHistoryProvider((
      clientId: clientId,
      viewerId: widget.viewerId,
    ));
    return ref
        .watch(history)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => _retry(
            'Could not load previous plans.',
            () => ref.invalidate(history),
          ),
          data: (plans) => plans.isEmpty
              ? const Text('No previous 15-day plans for this client.')
              : Column(
                  spacing: 8,
                  children: [
                    for (final plan in plans)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.calendar_today_outlined),
                          title: Text(
                            plan['title'] as String? ?? '15-day plan',
                          ),
                          subtitle: Text(_historyCaption(plan)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.pushNamed(
                            AppRoutes.dietPlanDetailsName,
                            pathParameters: {'id': plan['id'] as String},
                          ),
                        ),
                      ),
                  ],
                ),
        );
  }

  String _historyCaption(Map<String, dynamic> plan) {
    final status = AssignedClientPlanStatus.fromApi(plan['status']);
    final date = DateTime.tryParse(plan['created_at'] as String? ?? '');
    return [
      status.label,
      if (date != null) DateFormat.yMMMd().format(date.toLocal()),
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
