import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/support_chat/support_chat_escalation_status.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../model/authorization/account.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/status_badges.dart';
import '../../support_chat/widgets/support_chat_escalation_actions.dart';
import '../../support_chat/widgets/unread_badge.dart';

/// The dietitian's Staff Support conversation history.
///
/// Lists the dietitian's assigned clients whose Support Chat conversations
/// the dietitian is authorised to access. Each row shows the client name,
/// the latest message preview and time, and the escalation status where
/// applicable. Tapping a row opens the read-only conversation history.
class DietitianStaffSupportHistoryPage extends ConsumerStatefulWidget {
  const DietitianStaffSupportHistoryPage({super.key});

  static const keyPrefix = 'dietitian_staff_support_history';

  @override
  ConsumerState<DietitianStaffSupportHistoryPage> createState() =>
      _DietitianStaffSupportHistoryPageState();
}

class _DietitianStaffSupportHistoryPageState
    extends ConsumerState<DietitianStaffSupportHistoryPage> {
  final _clients = <AssignedClient>[];
  String? _nextCursor;
  String? _error;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch(_request));
  }

  Future<void> _reload() async {
    final request = ++_request;
    setState(() {
      _clients.clear();
      _nextCursor = null;
      _error = null;
      _loading = true;
    });
    await _fetch(request);
  }

  Future<void> _fetch(int request) async {
    try {
      final page = await ref
          .read(authorizationRepositoryProvider)
          .assignedClients(after: _nextCursor);
      if (!mounted || request != _request) return;
      setState(() {
        if (_nextCursor == null) _clients.clear();
        _clients.addAll(page.clients);
        _nextCursor = page.nextCursor;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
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
    unawaited(_fetch(++_request));
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider).asData?.value;
    final viewerId = session?.uid ?? '';

    return Scaffold(
      appBar: FitAppBar(
        title: 'Staff Support History',
        actions: [
          IconButton(
            onPressed: _loading ? null : _reload,
            tooltip: 'Refresh',
            icon: _loading
                ? const FitSpinner(size: AppSpacing.sm)
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _error != null
          ? FitErrorState(
              key: const Key('${DietitianStaffSupportHistoryPage.keyPrefix}_error'),
              title: 'Could not load your clients',
              message: _error!,
              onRetry: _reload,
            )
          : _loading
          ? const FitLoadingState(label: 'Loading your clients')
          : _clients.isEmpty
          ? FitPageList(
              onRefresh: _reload,
              children: const [
                FitEmptyState(
                  key: Key('${DietitianStaffSupportHistoryPage.keyPrefix}_empty'),
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'No assigned clients',
                  message:
                      'Clients assigned to you will appear here. Open a client to view their Support Chat history.',
                ),
              ],
            )
          : FitPageList(
              onRefresh: _reload,
              children: [
                for (final client in _clients)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: _SupportHistoryRow(
                      key: ValueKey(client.id),
                      client: client,
                      viewerId: viewerId,
                      onOpen: (clientId) =>
                          context.push(AppRoutes.dietitianClientSupportPath(
                            clientId,
                          )),
                    ),
                  ),
                if (_nextCursor != null)
                  FitLoadMore(
                    label: 'Load more clients',
                    loading: _loading,
                    onPressed: _loadMore,
                  ),
              ],
            ),
    );
  }
}

/// One client entry: name, latest message preview and time, escalation status.
class _SupportHistoryRow extends ConsumerWidget {
  const _SupportHistoryRow({
    super.key,
    required this.client,
    required this.viewerId,
    required this.onOpen,
  });

  final AssignedClient client;
  final String viewerId;
  final ValueChanged<String> onOpen;

  String get _name {
    final name = client.fullName.trim();
    return name.isEmpty ? client.email : name;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryTarget = (viewerId: viewerId, clientIds: client.id);
    final escalationTarget = (clientId: client.id, viewerId: viewerId);
    final summary = ref.watch(staffChatInboxProvider(summaryTarget));
    final escalation = ref.watch(supportChatEscalationProvider(escalationTarget));

    final preview = summary.value?[client.id]?.latest;
    final unread = summary.value?[client.id]?.unreadCount;
    final hasUnread = summary.value?[client.id] != null &&
        (unread == null || unread > 0);
    final escalationStatus = escalation.value?.status;
    final hasEscalation = escalationStatus != null &&
        escalationStatus != SupportChatEscalationStatus.notEscalated;

    final subtitle = preview != null
        ? switch (preview.senderRole) {
            'client' => 'Client: ${preview.text}',
            'staff' => 'Staff: ${preview.text}',
            'dietitian' => 'Dietitian: ${preview.text}',
            _ => preview.text,
          }
        : summary.hasError
        ? 'Conversation unavailable'
        : 'No messages yet';

    return ClipRRect(
      borderRadius: AppRadius.card,
      child: FitCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => onOpen(client.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                spacing: AppSpacing.md,
                children: [
                  FitAvatar(name: _name),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpacing.hairline,
                      children: [
                        Text(
                          _name,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          subtitle,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (hasEscalation)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: StatusChip(
                              label: supportChatEscalationStatusLabel(
                                escalationStatus,
                              ),
                              tone: supportChatEscalationStatusTone(
                                escalationStatus,
                              ),
                              icon: supportChatEscalationStatusIcon(
                                escalationStatus,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.34,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: AppSpacing.xxs,
                      children: [
                        if (preview != null)
                          Text(
                            _timestamp(context, preview.createdAt),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                              color: hasUnread
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (hasUnread)
                          if (unread == null)
                            const UnreadBadge()
                          else
                            Semantics(
                              label: unread == 1
                                  ? '1 unread message'
                                  : '$unread unread messages',
                              excludeSemantics: true,
                              child: Badge.count(
                                count: unread,
                                maxCount: 99,
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _timestamp(BuildContext context, DateTime createdAt) {
    final local = createdAt.toLocal();
    final today = DateTime.now();
    final format = MaterialLocalizations.of(context);
    if (DateUtils.isSameDay(local, today)) {
      return format.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
    }
    if (DateUtils.isSameDay(
      local,
      DateTime(today.year, today.month, today.day - 1),
    )) {
      return 'Yesterday';
    }
    return local.year == today.year
        ? format.formatShortMonthDay(local)
        : format.formatCompactDate(local);
  }
}
