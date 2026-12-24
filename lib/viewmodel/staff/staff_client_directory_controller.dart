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
  int _loadedPages = 1;
  Future<void>? _refreshTask;

  @override
  Future<StaffClientDirectory> build() {
    _generation++;
    _loadedPages = 1;
    _refreshTask = null;
    return _readPages(ref.watch(authorizationRepositoryProvider), 1);
  }

  Future<StaffClientDirectory> _readPages(
    AuthorizationRepository repository,
    int pageCount,
  ) async {
    final clients = <String, AssignedClient>{};
    String? next;
    for (var index = 0; index < pageCount; index++) {
      final page = await repository.assignedClients(after: next);
      for (final client in page.clients) {
        clients[client.id] = client;
      }
      next = page.nextCursor;
      if (next == null) break;
    }
    return (
      clients: clients.values.toList(),
      nextCursor: next,
      loadingMore: false,
      moreError: null,
    );
  }

  /// Replaces the loaded pages together, after reading fresh cursors.
  Future<void> refresh() {
    if (_refreshTask case final active?) return active;
    if (state.isLoading) return future.then<void>((_) {});

    final generation = ++_generation;
    return _refreshTask = _refresh(generation).whenComplete(() {
      if (ref.mounted && generation == _generation) _refreshTask = null;
    });
  }

  Future<void> _refresh(int generation) async {
    final current = state.asData?.value;
    if (current == null) {
      state = const AsyncLoading();
    } else if (current.loadingMore) {
      state = AsyncData((
        clients: current.clients,
        nextCursor: current.nextCursor,
        loadingMore: false,
        moreError: null,
      ));
    }

    try {
      final updated = await _readPages(
        ref.read(authorizationRepositoryProvider),
        _loadedPages,
      );
      if (ref.mounted && generation == _generation) state = AsyncData(updated);
    } catch (error, stack) {
      if (!ref.mounted || generation != _generation) return;
      if (current == null ||
          (error is AuthorizationRequestFailure && error.isAccessDenied)) {
        state = AsyncError(error, stack);
      }
      rethrow;
    }
  }

  Future<void> loadMore() async {
    final current = state.value;
    final cursor = current?.nextCursor;
    if (_refreshTask != null ||
        current == null ||
        cursor == null ||
        current.loadingMore) {
      return;
    }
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
    if (failure is AuthorizationRequestFailure && failure.isAccessDenied) {
      state = AsyncError(failure, StackTrace.current);
      return;
    }
    if (page != null) _loadedPages++;
    final clients = {
      for (final client in current.clients) client.id: client,
      for (final client in page?.clients ?? const <AssignedClient>[])
        client.id: client,
    };
    state = AsyncData((
      clients: clients.values.toList(),
      nextCursor: page == null ? cursor : page.nextCursor,
      loadingMore: false,
      moreError: failure,
    ));
  }
}
