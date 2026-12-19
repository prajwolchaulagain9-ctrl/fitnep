import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../model/authorization/account.dart';
import '../../../model/authorization/assigned_client.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';
import '../../shared/top_back_button.dart';

class AssignedClientsPage extends ConsumerStatefulWidget {
  const AssignedClientsPage({super.key});

  @override
  ConsumerState<AssignedClientsPage> createState() =>
      _AssignedClientsPageState();
}

class _AssignedClientsPageState extends ConsumerState<AssignedClientsPage> {
  final _clients = <AssignedClient>[];
  late final AppLifecycleListener _lifecycle;
  String _search = '';
  AssignedClientPlanStatus? _planStatus;
  String? _nextCursor;
  String? _error;
  Timer? _searchDebounce;
  Timer? _refreshTimer;
  int _request = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshVisible);
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          _clients.length <= 50) {
        _refreshVisible();
      }
    });
    unawaited(_fetch(_request));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _refreshTimer?.cancel();
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _reload({bool debounce = false}) async {
    _searchDebounce?.cancel();
    final request = ++_request;
    setState(() {
      _clients.clear();
      _nextCursor = null;
      _error = null;
      _loading = true;
    });
    if (debounce) {
      _searchDebounce = Timer(
        const Duration(milliseconds: 300),
        () => unawaited(_fetch(request)),
      );
    } else {
      await _fetch(request);
    }
  }

  void _refreshVisible() {
    if (_loading || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    setState(() => _loading = true);
    unawaited(_fetch(++_request));
  }

  Future<void> _fetch(int request, {String? after}) async {
    try {
      final page = await ref
          .read(authorizationRepositoryProvider)
          .assignedClients(
            search: _search.isEmpty ? null : _search,
            planStatus: _planStatus,
            after: after,
          );
      if (!mounted || request != _request) return;
      setState(() {
        if (after == null) _clients.clear();
        _clients.addAll(page.clients);
        _nextCursor = page.nextCursor;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _clients.clear();
        _nextCursor = null;
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not load assigned clients. Please try again.';
        _loading = false;
      });
    }
  }

  void _loadMore() {
    final cursor = _nextCursor;
    if (_loading || cursor == null) return;
    setState(() => _loading = true);
    unawaited(_fetch(_request, after: cursor));
  }

  Future<void> _open(AssignedClient client) async {
    await context.pushNamed(
      AppRoutes.dietitianAssignedClientName,
      pathParameters: {'id': client.id},
    );
    if (mounted) await _reload();
  }

  Future<void> _openRecords(AssignedClient client) async {
    await context.pushNamed(
      AppRoutes.assignedClientRecordsName,
      pathParameters: {'id': client.id},
      extra: client.fullName,
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(routeSessionProvider).value?.role;
    final isDietitian = role == FitNepRole.dietitian;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Assigned clients'),
        actions: [
          IconButton(
            onPressed: () => _reload(),
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (isDietitian)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(
                  children: [
                    TextField(
                      maxLength: 120,
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'Search by client name',
                        counterText: '',
                      ),
                      onChanged: (value) {
                        final search = value.trim();
                        if (search == _search) return;
                        _search = search;
                        unawaited(_reload(debounce: true));
                      },
                      onSubmitted: (_) => _reload(),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _planStatus?.apiValue ?? '',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Plan status',
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('All plans'),
                        ),
                        for (final status in AssignedClientPlanStatus.values)
                          if (status != AssignedClientPlanStatus.unavailable)
                            DropdownMenuItem(
                              value: status.apiValue,
                              child: Text(status.label),
                            ),
                      ],
                      onChanged: (value) {
                        _planStatus = value == null || value.isEmpty
                            ? null
                            : AssignedClientPlanStatus.fromApi(value);
                        unawaited(_reload());
                      },
                    ),
                  ],
                ),
              ),
            Expanded(child: _buildResults(role)),
          ],
        ),
      ),
    );
  }

  Widget _buildResults(FitNepRole? role) {
    if (_clients.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error, textAlign: TextAlign.center),
              TextButton(
                onPressed: () => _reload(),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          for (final client in _clients)
            _AssignedClientCard(
              key: ValueKey(client.id),
              client: client,
              onOpen: switch (role) {
                FitNepRole.dietitian => () => _open(client),
                // Staff only get the read-only records view; clinical intake
                // stays behind view_assigned_client_records.
                FitNepRole.staff => () => _openRecords(client),
                _ => null,
              },
            ),
          if (_clients.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                _search.isEmpty && _planStatus == null
                    ? 'No active clients are assigned to you.'
                    : 'No assigned clients match your search and filters.',
                textAlign: TextAlign.center,
              ),
            ),
          if (_nextCursor != null)
            Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: _loadMore,
                      child: const Text('Load more'),
                    ),
            ),
        ],
      ),
    );
  }
}

class _AssignedClientCard extends StatelessWidget {
  const _AssignedClientCard({
    required this.client,
    required this.onOpen,
    super.key,
  });

  final AssignedClient client;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lastActivity = client.lastActivityAt;
    final activityLabel = lastActivity == null
        ? 'No activity recorded'
        : MaterialLocalizations.of(context)
              .formatMediumDate(lastActivity.toLocal());
    final intake = client.intakeStatus;
    final onboarding = client.onboarding;
    // Staff list rows carry only identity and onboarding progress, so the
    // plan and activity metrics only appear when the server supplies them.
    final hasMetrics =
        client.packageStatus != 'Status unavailable' ||
        client.planStatus != AssignedClientPlanStatus.unavailable ||
        intake != null ||
        lastActivity != null;
    final name = client.fullName.isEmpty ? client.email : client.fullName;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FitCard(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: CircleAvatar(
                    radius: 22,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Text(
                      _initials(name),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleMedium),
                      Text(
                        client.email,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onOpen != null) const Icon(Icons.chevron_right),
              ],
            ),
            if (onboarding != null) ...[
              const SizedBox(height: 12),
              _OnboardingSummary(summary: onboarding),
            ],
            if (hasMetrics) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusChip(
                    label: 'Package: ${client.packageStatus}',
                    tone: packageStatusLabelTone(client.packageStatus),
                  ),
                  StatusChip(
                    label: 'Plan: ${client.planStatus.label}',
                    tone: planStatusTone(client.planStatus),
                  ),
                  if (intake != null)
                    StatusChip(
                      label: 'Intake: $intake',
                      tone: intakeStatusLabelTone(intake),
                    ),
                  StatusChip(
                    label: 'Last activity: $activityLabel',
                    icon: Icons.schedule_rounded,
                    tone: FitTone.neutral,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
    return letters.isEmpty ? '?' : letters;
  }
}

class _OnboardingSummary extends StatelessWidget {
  const _OnboardingSummary({required this.summary});

  final OnboardingProgressSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = summary.total == 0
        ? 0.0
        : summary.completedCount / summary.total;
    final complete = summary.completedCount >= summary.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          complete
              ? 'Onboarding complete'
              : 'Onboarding: ${summary.completedCount} of ${summary.total} steps completed',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: progress,
          minHeight: 4,
          borderRadius: BorderRadius.circular(4),
          semanticsLabel: 'Onboarding progress',
        ),
        const SizedBox(height: 6),
        Text(
          complete
              ? 'All six steps are complete.'
              : 'Current step: ${summary.currentStepLabel}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
