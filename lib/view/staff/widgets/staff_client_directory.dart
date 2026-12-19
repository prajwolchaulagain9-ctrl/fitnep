import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/assigned_client.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/staff_client_directory_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../account/widgets/account_header.dart' show accountInitials;
import '../../shared/top_back_button.dart';

/// A staff page that starts with the assigned clients: the staff member picks
/// one to open that client's plans, chat or meal photos. Only the client's
/// name, email and onboarding progress are listed; nothing is read from a
/// client's records until one is chosen.
class StaffClientDirectoryPage extends ConsumerWidget {
  const StaffClientDirectoryPage({
    required this.title,
    required this.intro,
    required this.onOpen,
    this.header,
    super.key,
  });

  final String title;
  final String intro;

  /// Shown above the clients, for example a link to plan reviews.
  final Widget? header;
  final ValueChanged<AssignedClient> onOpen;

  static ValueKey<String> clientKey(String id) => ValueKey('staff_client_$id');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final directory = ref.watch(staffClientDirectoryProvider);
    Future<void> refresh() async {
      ref.invalidate(staffClientDirectoryProvider);
      await ref
          .read(staffClientDirectoryProvider.future)
          .then<void>((_) {}, onError: (Object _) {});
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(title),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  if (header case final header?) ...[
                    header,
                    const SizedBox(height: 24),
                  ],
                  const SectionHeader(title: 'Your clients'),
                  const SizedBox(height: 4),
                  Text(
                    intro,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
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
                      for (final client in data.clients)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ClientRow(
                            key: clientKey(client.id),
                            client: client,
                            onTap: () => onOpen(client),
                          ),
                        ),
                      if (data.moreError case final error?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              friendlyErrorMessage(
                                error,
                                action: 'load more clients',
                              ),
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        ),
                      if (data.nextCursor != null)
                        data.loadingMore
                            ? const FitLoadingState(
                                label: 'Loading more clients',
                              )
                            : OutlinedButton(
                                onPressed: ref
                                    .read(staffClientDirectoryProvider.notifier)
                                    .loadMore,
                                child: const Text('Load more clients'),
                              ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClientRow extends StatelessWidget {
  const _ClientRow({required this.client, required this.onTap, super.key});

  final AssignedClient client;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final named = client.fullName.trim().isNotEmpty;
    return FitCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: ExcludeSemantics(
          child: CircleAvatar(
            backgroundColor: colors.primaryContainer,
            foregroundColor: colors.onPrimaryContainer,
            child: Text(
              accountInitials(named ? client.fullName : client.email),
              textScaler: TextScaler.noScaling,
            ),
          ),
        ),
        title: Text(named ? client.fullName : client.email),
        subtitle: named ? Text(client.email) : null,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
  }
}
