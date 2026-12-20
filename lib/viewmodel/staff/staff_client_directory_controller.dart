import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/assigned_client.dart';
import '../../repo/authorization/authorization_repository.dart';

typedef StaffClientDirectory = ({
  List<AssignedClient> clients,
  String? nextCursor,
  bool loadingMore,
  Object? moreError,
});

/// The staff member's assigned clients, a page at a time, for the Plans, Chat
/// and Meal photos pages. Never watch this on Home: it is a paged list, so
/// its length is not a total.
final staffClientDirectoryProvider =
    AsyncNotifierProvider.autoDispose<
      StaffClientDirectoryController,
      StaffClientDirectory
    >(StaffClientDirectoryController.new, retry: (_, _) => null);

class StaffClientDirectoryController
    extends AsyncNotifier<StaffClientDirectory> {
  int _generation = 0;

  @override
  Future<StaffClientDirectory> build() async {
    _generation++;
    final page = await ref
        .watch(authorizationRepositoryProvider)
        .assignedClients();
    return (
      clients: page.clients,
      nextCursor: page.nextCursor,
      loadingMore: false,
      moreError: null,
    );
  }

  Future<void> loadMore() async {
    final current = state.value;
    final cursor = current?.nextCursor;
    if (current == null || cursor == null || current.loadingMore) return;
    final generation = _generation;
    state = AsyncData((
      clients: current.clients,
      nextCursor: cursor,
      loadingMore: true,
      moreError: null,
    ));
    AssignedClientPage? page;
    Object? failure;
    try {
      page = await ref
          .read(authorizationRepositoryProvider)
          .assignedClients(after: cursor);
    } catch (error) {
      failure = error;
    }
    if (!ref.mounted || generation != _generation) return;
    state = AsyncData((
      clients: [...current.clients, ...?page?.clients],
      nextCursor: page == null ? cursor : page.nextCursor,
      loadingMore: false,
      moreError: failure,
    ));
  }
}
