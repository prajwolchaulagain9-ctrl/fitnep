import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../model/support_chat/staff_chat_summary.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/staff_client_directory_controller.dart';
import '../../../viewmodel/support_chat/support_chat_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../follow_ups.dart';
import '../../routes/route_access_gate.dart';
import '../../support_chat/widgets/support_chat_quick_replies_sheet.dart';
import 'staff_chat_inbox_row.dart';

/// A staff page that starts with the assigned clients: the staff member picks
/// one to open that client's plans, chat or meal photos. The chat tab
/// includes the authorized inbox summary for each listed conversation.
class StaffClientDirectoryPage extends ConsumerStatefulWidget {
  const StaffClientDirectoryPage({
    required this.title,
    required this.intro,
    required this.onOpen,
    this.header,
    this.chat = false,
    super.key,
  });

  final String title;
  final String intro;
  final bool chat;

  /// Shown above the clients, for example a link to plan reviews.
  final Widget? header;
  final FutureOr<void> Function(AssignedClient) onOpen;

  static ValueKey<String> clientKey(String id) => ValueKey('staff_client_$id');

  @override
  ConsumerState<StaffClientDirectoryPage> createState() => _DirectoryState();
}

class _DirectoryState extends ConsumerState<StaffClientDirectoryPage> {
  String query = '';
  bool _showArchived = false;
  AppLifecycleListener? _lifecycle;
  Future<void>? _refreshTask;
  bool _refreshFromToolbar = false;

  @override
  void initState() {
    super.initState();
    if (widget.chat) {
      _lifecycle = AppLifecycleListener(
        onResume: () {
          if (ModalRoute.isCurrentOf(context) ?? true) {
            unawaited(_refresh(reloadClients: false));
          }
        },
      );
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _search(String value) =>
      setState(() => query = value.trim().toLowerCase());
  bool _matches(AssignedClient client) =>
      client.fullName.toLowerCase().contains(query) ||
      client.email.toLowerCase().contains(query);

  ({String viewerId, String clientIds})? _inboxTarget(
    StaffClientDirectory? directory,
    String? viewerId,
  ) {
    if (viewerId == null || directory == null || directory.clients.isEmpty) {
      return null;
    }
    final ids = directory.clients.map((client) => client.id).toList()..sort();
    return (viewerId: viewerId, clientIds: ids.join(','));
  }

  Future<void> _refresh({bool reloadClients = true, bool fromToolbar = false}) {
    if (_refreshTask case final active?) return active;
    final task = _reload(reloadClients: reloadClients).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _refreshTask = null;
        _refreshFromToolbar = false;
      });
    });
    setState(() {
      _refreshTask = task;
      _refreshFromToolbar = fromToolbar;
    });
    return task;
  }

  Future<void> _reload({required bool reloadClients}) async {
    final viewerId = widget.chat
        ? ref.read(routeSessionProvider).asData?.value?.uid
        : null;
    final oldTarget = _inboxTarget(
      ref.read(staffClientDirectoryProvider).asData?.value,
      viewerId,
    );
    if (reloadClients) {
      try {
        await ref.read(staffClientDirectoryProvider.notifier).refresh();
      } catch (error) {
        if (mounted && ref.read(staffClientDirectoryProvider).asData != null) {
          ScaffoldMessenger.of(context).showMessage(
            friendlyErrorMessage(error, action: 'refresh your clients'),
            tone: FitTone.warning,
          );
        }
      }
    }
    if (!mounted || !widget.chat) return;
    final currentViewerId = ref.read(routeSessionProvider).asData?.value?.uid;
    if (viewerId != currentViewerId) return;
    final target = _inboxTarget(
      ref.read(staffClientDirectoryProvider).asData?.value,
      currentViewerId,
    );
    if (target == null) return;
    final provider = staffChatInboxProvider(target);
    try {
      // New assignments already load through the provider for that set of clients.
      if (target == oldTarget) ref.invalidate(provider);
      await ref.read(provider.future);
    } catch (_) {
      // The inbox shows a retry message and removes previews that could not be confirmed.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final directory = ref.watch(staffClientDirectoryProvider);
    final session = widget.chat
        ? ref.watch(routeSessionProvider).asData?.value
        : null;
    final viewerId = session?.uid;
    final target = _inboxTarget(directory.asData?.value, viewerId);
    final inbox = target == null
        ? null
        : ref.watch(staffChatInboxProvider(target));
    final summaries = inbox?.hasError == true ? null : inbox?.value;

    final list = FitPageList(
      onRefresh: _refresh,
      children: [
        if (widget.header case final header?) ...[
          header,
          const SizedBox(height: AppSpacing.section),
        ],
        if (!widget.chat) ...[
          const SectionHeader(title: 'Your clients'),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            widget.intro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        if (widget.chat) ...[
          FitSearchField(
            label: 'Find a conversation',
            hint: 'Name or email',
            onChanged: _search,
            onClear: () => _search(''),
          ),
          const SizedBox(height: AppSpacing.lg),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilterChip(
              label: const Text('Archived'),
              selected: _showArchived,
              onSelected: (value) => setState(() => _showArchived = value),
            ),
          ),
          if (inbox?.hasError == true) ...[
            const FitNotice(
              message: 'Chat previews are unavailable. Refresh to try again.',
              tone: FitTone.warning,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
        ...directory.when(
          skipLoadingOnRefresh: false,
          loading: () => const [FitLoadingState(label: 'Loading your clients')],
          error: (error, _) => [
            FitErrorState(
              title: 'Could not load your clients',
              message: friendlyErrorMessage(error, action: 'load your clients'),
              onRetry: _refresh,
            ),
          ],
          data: (data) => [
            if (data.clients.isEmpty && data.nextCursor == null)
              const FitEmptyState(
                icon: Icons.people_outline_rounded,
                title: 'No assigned clients',
                message: 'Clients assigned to you will appear here.',
              ),
            if (query.isNotEmpty &&
                data.clients.isNotEmpty &&
                !data.clients.any(_matches))
              Text(
                data.nextCursor == null ? 'No matching clients' : 'No matches yet. Load more clients to continue searching.',
              ),
            if (widget.chat &&
                _showArchived &&
                summaries != null &&
                _visibleClients(data.clients, summaries).isEmpty)
              const FitEmptyState(
                icon: Icons.archive_outlined,
                title: 'No archived conversations',
              ),
            for (final client in _visibleClients(data.clients, summaries))
              Padding(
                key: ValueKey(client.id),
                padding: EdgeInsets.only(
                  bottom: widget.chat ? AppSpacing.sm : AppSpacing.md,
                ),
                child: widget.chat
                    ? StaffChatInboxRow(
                        key: StaffClientDirectoryPage.clientKey(client.id),
                        client: client,
                        summary: summaries?[client.id],
                        viewerId: viewerId,
                        onChanged: () => _refresh(reloadClients: false),
                        onOpen: () async {
                          await widget.onOpen(client);
                          if (mounted) await _refresh(reloadClients: false);
                        },
                      )
                    : StaffClientRow(
                        trailing: AddFollowUp(client.id, compact: true),
                        key: StaffClientDirectoryPage.clientKey(client.id),
                        client: client,
                        onTap: () => widget.onOpen(client),
                      ),
              ),
            if (data.nextCursor != null)
              FitLoadMore(
                label: 'Load more clients',
                loading: data.loadingMore,
                loadingLabel: 'Loading more clients',
                error: data.moreError == null
                    ? null
                    : friendlyErrorMessage(
                        data.moreError,
                        action: 'load more clients',
                      ),
                onPressed: _refreshTask == null
                    ? ref.read(staffClientDirectoryProvider.notifier).loadMore
                    : null,
              ),
          ],
        ),
      ],
    );
    return Scaffold(
      appBar: FitAppBar(
        title: widget.title,
        actions: [
          if (viewerId != null &&
              session!.authorization.hasPermission('manage_own_quick_replies'))
            IconButton(
              tooltip: 'Quick replies',
              onPressed: () => showSupportChatQuickReplies(context, viewerId),
              icon: const Icon(Icons.quickreply_outlined),
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshTask == null
                ? () => _refresh(fromToolbar: true)
                : null,
            icon: _refreshFromToolbar
                ? const FitSpinner(semanticsLabel: 'Refreshing')
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: widget.chat ? SlidableAutoCloseBehavior(child: list) : list,
    );
  }

  List<AssignedClient> _visibleClients(
    List<AssignedClient> clients,
    Map<String, StaffChatSummary>? summaries,
  ) {
    final visible = clients.where((client) {
      if (!_matches(client)) return false;
      return !widget.chat ||
          (summaries?[client.id]?.archived == true) == _showArchived;
    }).toList();
    if (summaries == null) return visible;
    return visible..sort((left, right) {
      final a = summaries[left.id]?.latest?.createdAt;
      final b = summaries[right.id]?.latest?.createdAt;
      if (a == null && b != null) return 1;
      if (a != null && b == null) return -1;
      final recency = a != null && b != null ? b.compareTo(a) : 0;
      if (recency != 0) return recency;
      final byName = left.fullName.toLowerCase().compareTo(
        right.fullName.toLowerCase(),
      );
      return byName == 0 ? left.id.compareTo(right.id) : byName;
    });
  }
}

/// One assigned client in a staff list: initials, name and email.
class StaffClientRow extends StatelessWidget {
  const StaffClientRow({
    required this.client,
    required this.onTap,
    this.trailing = const Icon(Icons.chevron_right_rounded),
    super.key,
  });

  final AssignedClient client;
  final VoidCallback onTap;

  /// A chevron, or a status icon where the row selects the client.
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final named = client.fullName.trim().isNotEmpty;
    final name = named ? client.fullName : client.email;
    return FitCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: FitAvatar(name: name),
        title: Text(name),
        subtitle: named ? Text(client.email) : null,
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }
}
