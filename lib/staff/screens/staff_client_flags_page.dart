import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/client_flags.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../follow_ups/add_follow_up.dart';
import '../../routes/app_routes.dart';

class StaffClientFlagsPage extends ConsumerStatefulWidget {
  const StaffClientFlagsPage({super.key, required this.viewerId});
  final String viewerId;

  @override
  ConsumerState<StaffClientFlagsPage> createState() => _FlagsState();
}

class _FlagsState extends ConsumerState<StaffClientFlagsPage> {
  late final AppLifecycleListener lifecycle;
  bool inactiveOnly = false;

  void reload() => ref.invalidate(clientFlagsProvider(widget.viewerId));

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: reload);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(clientFlagsProvider(widget.viewerId));
    return Scaffold(
      appBar: FitAppBar(
        title: 'Client flags',
        actions: [
          IconButton(
            tooltip: 'Refresh flags',
            onPressed: result.isLoading ? null : reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: result.when(
              skipLoadingOnRefresh: false,
              loading: () =>
                  const FitLoadingState(label: 'Loading client flags'),
              error: (_, _) => Center(
                child: TextButton.icon(
                  onPressed: reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Could not load flags. Try again'),
                ),
              ),
              data: (data) {
                final inactive = data.clients
                    .where((c) => c.inactiveDays != null)
                    .toList();
                final clients = inactiveOnly ? inactive : data.clients;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text('All flags (${data.clients.length})'),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('Inactive (${inactive.length})'),
                          ),
                        ],
                        selected: {inactiveOnly},
                        onSelectionChanged: (values) =>
                            setState(() => inactiveOnly = values.single),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        inactiveOnly
                            ? 'No app activity for ${_days(data.inactiveDays)} or more, longest first.'
                            : 'Only flags your assigned clients allow you to see are shown.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Expanded(
                      child: clients.isEmpty
                          ? Center(
                              child: Text(
                                inactiveOnly
                                    ? 'No inactive clients'
                                    : 'No current flags',
                              ),
                            )
                          : ListView.separated(
                              key: ValueKey(inactiveOnly),
                              padding: const EdgeInsets.all(16),
                              itemCount: clients.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (context, index) {
                                final client = clients[index];
                                return FitCard(
                                  key: ValueKey(client.id),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        client.name,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      const SizedBox(height: 8),
                                      if (client.inactiveDays case final days?)
                                        Text('Inactive for ${_days(days)}'),
                                      if (client.missingMeals)
                                        Text(
                                          'No meals logged in the last ${_days(data.mealDays)}',
                                        ),
                                      if (client.overdueWeight)
                                        const Text('Weight update overdue'),
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          if (client.canChat)
                                            OutlinedButton.icon(
                                              icon: const Icon(
                                                Icons.chat_bubble_outline,
                                              ),
                                              label: const Text(
                                                'Staff Support',
                                              ),
                                              onPressed: () async {
                                                await context.push(
                                                  AppRoutes.staffClientChat(
                                                    client.id,
                                                  ),
                                                  extra: client.name,
                                                );
                                                if (mounted) reload();
                                              },
                                            ),
                                          AddFollowUp(client.id),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

String _days(int n) => n == 1 ? '1 day' : '$n days';
