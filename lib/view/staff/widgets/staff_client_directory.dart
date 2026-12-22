import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../../../viewmodel/staff/staff_client_directory_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../follow_ups.dart';
import '../../support_chat/widgets/unread_badge.dart';

/// A staff page that starts with the assigned clients: the staff member picks
/// one to open that client's plans, chat or meal photos. Only the client's
/// name, email and onboarding progress are listed; nothing is read from a
/// client's records until one is chosen.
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
  final ValueChanged<AssignedClient> onOpen;

  static ValueKey<String> clientKey(String id) => ValueKey('staff_client_$id');

  @override
  ConsumerState<StaffClientDirectoryPage> createState() => _DirectoryState();
}

class _DirectoryState extends ConsumerState<StaffClientDirectoryPage> {
  String query = '';
  void _search(String value) =>
      setState(() => query = value.trim().toLowerCase());
  bool _matches(AssignedClient client) =>
      client.fullName.toLowerCase().contains(query) ||
      client.email.toLowerCase().contains(query);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final directory = ref.watch(staffClientDirectoryProvider);
    Future<void> refresh() async {
      ref.invalidate(staffClientDirectoryProvider);
      await ref
          .read(staffClientDirectoryProvider.future)
          .then<void>((_) {}, onError: (Object _) {});
    }

    return Scaffold(
      appBar: FitAppBar(
        title: widget.title,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageList(
        onRefresh: refresh,
        children: [
          if (widget.header case final header?) ...[
            header,
            const SizedBox(height: AppSpacing.section),
          ],
          const SectionHeader(title: 'Your clients'),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            widget.intro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          if (widget.chat) ...[
            FitSearchField(
              label: 'Find a client',
              hint: 'Name or email',
              onChanged: _search,
              onClear: () => _search(''),
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
          ...directory.when(
            skipLoadingOnRefresh: false,
            loading: () => const [
              FitLoadingState(label: 'Loading your clients'),
            ],
            error: (error, _) => [
              FitErrorState(
                title: 'Could not load your clients',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your clients',
                ),
                onRetry: refresh,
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
              for (final client in data.clients.where(_matches))
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: StaffClientRow(
                    trailing: AddFollowUp(client.id, compact: true),
                    chat: widget.chat,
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
                  onPressed: ref
                      .read(staffClientDirectoryProvider.notifier)
                      .loadMore,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One assigned client in a staff list: initials, name, email and unread count.
class StaffClientRow extends ConsumerWidget {
  const StaffClientRow({
    required this.client,
    required this.onTap,
    this.trailing = const Icon(Icons.chevron_right_rounded),
    this.chat = false,
    super.key,
  });

  final AssignedClient client;
  final bool chat;
  final VoidCallback onTap;

  /// A chevron, or a status icon where the row selects the client.
  final Widget trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final named = client.fullName.trim().isNotEmpty;
    final name = named ? client.fullName : client.email;

    // Look up this client's conversation to show unread count.
    final conversations = ref.watch(supportConversationsProvider);
    final unreadCount = conversations.when(
      data: (convs) {
        try {
          final conv = convs.firstWhere((c) => c.clientId == client.id);
          return conv.staffHasUnread ? 1 : 0;
        } on StateError {
          return 0;
        }
      },
      loading: () => 0,
      error: (_, _) => 0,
    );

    return FitCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: chat
            ? Badge(
                backgroundColor: Theme.of(context).colorScheme.tertiary,
                textColor: Theme.of(context).colorScheme.onTertiary,
                alignment: Alignment.bottomRight,
                offset: const Offset(-6, -12),
                label: const Icon(Icons.chat_bubble_rounded, size: 11),
                child: FitAvatar(name: name),
              )
            : FitAvatar(name: name),
        title: Text(name),
        subtitle: named ? Text(client.email) : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (unreadCount > 0) UnreadBadge(count: unreadCount),
            const SizedBox(width: 6),
            trailing,
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}
