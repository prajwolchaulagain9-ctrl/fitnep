import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/admin/client_entity.dart';
import '../../../viewmodel/admin/client_list_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authentication/confirm_sign_out.dart';
import '../../routes/app_routes.dart';
import '../../shared/status_badges.dart';
import '../widgets/client_card.dart';

/// The admin Clients tab. Its app bar holds search, filters and the links to
/// the admin's other tools, and scrolls away with the list.
class ClientListPage extends ConsumerStatefulWidget {
  const ClientListPage({super.key});

  @override
  ConsumerState<ClientListPage> createState() => _ClientListPageState();
}

class _ClientListPageState extends ConsumerState<ClientListPage> {
  final _searchController = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters(ClientListController controller) {
    controller.clearFilters();
    _searchController.clear();
    setState(() => _searching = false);
  }

  void _open(_ClientListAction action) {
    final path = action.path;
    if (path == null) {
      confirmAndSignOut(context, ref);
    } else {
      context.push(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(clientListControllerProvider);
    final controller = ref.read(clientListControllerProvider.notifier);
    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (context, _) => [
          _buildAppBar(context, state, controller),
        ],
        body: _buildBody(context, state, controller),
      ),
    );
  }

  Widget _buildAppBar(
    BuildContext context,
    ClientListState state,
    ClientListController controller,
  ) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).width < 480;
    final filterCount = state.filters.activeCount;
    return SliverAppBar(
      automaticallyImplyLeading: false,
      floating: true,
      snap: true,
      title: _searching
          ? TextField(
              controller: _searchController,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: controller.updateSearch,
              decoration: InputDecoration(
                hintText: 'Search by name...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Close search',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    setState(() => _searching = false);
                    _searchController.clear();
                    controller.updateSearch('');
                  },
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Clients'),
                Text(
                  '${state.filteredClients.length} of '
                  '${state.allClients.length} clients',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
      actions: _searching
          ? const [SizedBox(width: AppSpacing.sm)]
          : [
              IconButton(
                icon: const Icon(Icons.search_rounded),
                tooltip: 'Search clients',
                onPressed: () => setState(() => _searching = true),
              ),
              IconButton(
                icon: Badge.count(
                  count: filterCount,
                  isLabelVisible: filterCount > 0,
                  child: const Icon(Icons.tune_rounded),
                ),
                tooltip: 'Filter',
                onPressed: () => showFitSheet<void>(
                  context,
                  builder: (_) =>
                      _FilterSheet(state: state, controller: controller),
                ),
              ),
              if (compact)
                PopupMenuButton<_ClientListAction>(
                  tooltip: 'More options',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: _open,
                  itemBuilder: (_) => [
                    for (final action in _ClientListAction.values) ...[
                      if (action == _ClientListAction.signOut)
                        const PopupMenuDivider(),
                      PopupMenuItem(
                        value: action,
                        child: Row(
                          spacing: AppSpacing.md,
                          children: [
                            Icon(action.icon),
                            Flexible(child: Text(action.label)),
                          ],
                        ),
                      ),
                    ],
                  ],
                )
              else
                for (final action in _ClientListAction.values)
                  IconButton(
                    icon: Icon(action.icon),
                    tooltip: action.label,
                    onPressed: () => _open(action),
                  ),
            ],
      bottom: filterCount > 0 || state.searchQuery.isNotEmpty
          ? PreferredSize(
              preferredSize: const Size.fromHeight(AppSizes.tapTarget),
              child: _ActiveFiltersBar(
                state: state,
                onClear: () => _clearFilters(controller),
              ),
            )
          : null,
    );
  }

  Widget _buildBody(
    BuildContext context,
    ClientListState state,
    ClientListController controller,
  ) {
    if (state.isLoading) {
      return const FitLoadingState(label: 'Loading clients...');
    }
    if (state.errorMessage case final message?) {
      return FitErrorState(
        icon: Icons.wifi_off_rounded,
        title: 'Failed to load clients',
        message: message,
        onRetry: controller.refresh,
      );
    }
    final clients = state.filteredClients;
    if (clients.isEmpty) {
      final narrowed = state.searchQuery.isNotEmpty || !state.filters.isEmpty;
      return FitEmptyState(
        icon: Icons.person_search_rounded,
        title: 'No clients found',
        message: narrowed
            ? 'Try different search terms or clear the active filters.'
            : 'There are no clients registered yet.',
        action: narrowed
            ? OutlinedButton.icon(
                onPressed: () => _clearFilters(controller),
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Clear filters'),
              )
            : null,
      );
    }
    return FitPageList.builder(
      onRefresh: controller.refresh,
      itemCount: clients.length,
      itemBuilder: (context, index) => ClientCard(
        client: clients[index],
        onTap: () => context.push('/admin/clients/${clients[index].id}'),
      ),
    );
  }
}

/// The admin's other tools: icons on a wide screen, a menu on a phone.
enum _ClientListAction {
  packages(
    'Package management',
    Icons.inventory_2_outlined,
    AppRoutes.adminPackages,
  ),
  staffAccounts(
    'Manage staff accounts',
    Icons.manage_accounts_outlined,
    AppRoutes.adminStaffAccounts,
  ),
  notifications(
    'Notifications',
    Icons.notifications_none_rounded,
    AppRoutes.notifications,
  ),
  auditLog('Audit log', Icons.history_rounded, AppRoutes.auditLog),
  signOut('Sign out', Icons.logout_rounded, null);

  const _ClientListAction(this.label, this.icon, this.path);

  final String label;
  final IconData icon;

  /// The page it opens; null signs out.
  final String? path;
}

class _ActiveFiltersBar extends StatelessWidget {
  final ClientListState state;
  final VoidCallback onClear;

  const _ActiveFiltersBar({required this.state, required this.onClear});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: AppSizes.tapTarget,
    child: Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.lg,
        right: AppSpacing.xxs,
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: AppSpacing.xs,
                children: [
                  if (state.searchQuery.isNotEmpty)
                    StatusChip(
                      label: '"${state.searchQuery}"',
                      icon: Icons.search_rounded,
                    ),
                  for (final package in state.filters.packages)
                    StatusChip(
                      label: package,
                      icon: Icons.inventory_2_outlined,
                      tone: FitTone.info,
                    ),
                  for (final status in state.filters.statuses)
                    AccountStatusChip(active: status == ClientStatus.active),
                  for (final dietitian in state.filters.dietitians)
                    StatusChip(
                      label: dietitian,
                      icon: Icons.person_outline_rounded,
                    ),
                ],
              ),
            ),
          ),
          TextButton(onPressed: onClear, child: const Text('Clear all')),
        ],
      ),
    ),
  );
}

class _FilterSheet extends StatefulWidget {
  final ClientListState state;
  final ClientListController controller;

  const _FilterSheet({required this.state, required this.controller});

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late final Set<String> _packages = {...widget.state.filters.packages};
  late final Set<ClientStatus> _statuses = {...widget.state.filters.statuses};
  late final Set<String> _dietitians = {...widget.state.filters.dietitians};

  List<Widget> _group<T>(
    String title,
    Iterable<T> options,
    Set<T> selected, [
    String Function(T option)? label,
  ]) => [
    const SizedBox(height: AppSpacing.sm),
    Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    ),
    for (final option in options)
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label?.call(option) ?? '$option'),
        value: selected.contains(option),
        onChanged: (checked) => setState(
          () =>
              checked == true ? selected.add(option) : selected.remove(option),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) => FitSheetBody(
    title: 'Filter clients',
    trailing: TextButton(
      onPressed: () => setState(() {
        _packages.clear();
        _statuses.clear();
        _dietitians.clear();
      }),
      child: const Text('Clear all'),
    ),
    footer: FilledButton(
      onPressed: () {
        widget.controller.updateFilters(
          ClientFilters(
            packages: _packages,
            statuses: _statuses,
            dietitians: _dietitians,
          ),
        );
        Navigator.pop(context);
      },
      child: const Text('Apply filters'),
    ),
    children: [
      ..._group(
        'Package',
        widget.state.availablePackages.toList()..sort(),
        _packages,
      ),
      ..._group(
        'Account status',
        ClientStatus.values,
        _statuses,
        (status) => status == ClientStatus.active ? 'Active' : 'Inactive',
      ),
      ..._group(
        'Assigned dietitian',
        widget.state.availableDietitians.toList()..sort(),
        _dietitians,
      ),
    ],
  );
}
