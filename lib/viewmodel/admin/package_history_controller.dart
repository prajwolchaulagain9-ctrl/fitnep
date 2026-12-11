import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/admin/package_history_entity.dart';
import '../../repo/admin/package_repository.dart';
import 'package_management_controller.dart';
import '../../repo/shared/friendly_error.dart';

class PackageHistoryState {
  final List<PackageHistoryEntity> history;
  final bool isLoading;
  final String? errorMessage;

  const PackageHistoryState({
    this.history = const [],
    this.isLoading = false,
    this.errorMessage,
  });

  PackageHistoryState copyWith({
    List<PackageHistoryEntity>? history,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PackageHistoryState(
      history: history ?? this.history,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    );
  }
}

class PackageHistoryController extends Notifier<PackageHistoryState> {
  late PackageRepository _repository;
  int _generation = 0;

  @override
  PackageHistoryState build() {
    _generation++;
    _repository = ref.watch(packageRepositoryProvider);
    Future<void>.microtask(refresh);
    return const PackageHistoryState(isLoading: true);
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final generation = _generation;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final history = await _repository.getPackageHistory();
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        history: history,
        isLoading: false,
        clearError: true,
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: friendlyErrorMessage(
          error,
          action: 'load package history',
        ),
      );
    }
  }
}

final packageHistoryControllerProvider =
    NotifierProvider<PackageHistoryController, PackageHistoryState>(
      PackageHistoryController.new,
    );
