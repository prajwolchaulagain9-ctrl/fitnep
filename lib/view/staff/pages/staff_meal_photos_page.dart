import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/meal_photo_review.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../viewmodel/staff/meal_photo_review_queue_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../client/widgets/meal_photo_history_section.dart';
import '../../routes/app_routes.dart';
import '../widgets/meal_photo_review_row.dart';

class StaffMealPhotosPage extends ConsumerStatefulWidget {
  const StaffMealPhotosPage({required this.viewerId, super.key});

  final String viewerId;

  @override
  ConsumerState<StaffMealPhotosPage> createState() =>
      _StaffMealPhotosPageState();
}

class _StaffMealPhotosPageState extends ConsumerState<StaffMealPhotosPage> {
  late final AppLifecycleListener _lifecycle;
  String? _clientId;
  String? _clientName;
  DateTime? _uploadDate;
  MealPhotoReviewStatus? _status;

  MealPhotoReviewFilters get _filters => (
    viewerId: widget.viewerId,
    clientId: _clientId,
    uploadDate: _uploadDate?.toIso8601String().substring(0, 10),
    status: _status,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(mealPhotoReviewQueueProvider(_filters));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() => ref
      .refresh(mealPhotoReviewQueueProvider(_filters).future)
      .then<void>((_) {}, onError: (Object _) {});

  Future<void> _chooseClient(Map<String, String> clients) async {
    final selected = await showFitSheet<String>(
      context,
      builder: (sheet) => FitSheetBody(
        title: 'Filter by client',
        children: [
          FitSettingsTile(
            icon: Icons.groups_outlined,
            title: 'All clients',
            onTap: () => Navigator.pop(sheet, ''),
          ),
          for (final client in clients.entries)
            FitSettingsTile(
              icon: Icons.person_outline_rounded,
              title: client.value,
              onTap: () => Navigator.pop(sheet, client.key),
            ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _clientId = selected.isEmpty ? null : selected;
      _clientName = clients[selected];
    });
  }

  Future<void> _chooseDate() async {
    final now = nepalWallClock(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final chosen = await showDatePicker(
      context: context,
      initialDate: _uploadDate ?? today,
      firstDate: DateTime(2000),
      lastDate: today,
      helpText: 'Upload date (Nepal time)',
    );
    if (mounted && chosen != null) setState(() => _uploadDate = chosen);
  }

  Future<void> _openPhoto(MealPhotoReview review) async {
    await context.pushNamed<void>(
      AppRoutes.assignedClientMealPhotoPreviewName,
      pathParameters: {'id': review.clientId, 'photoId': review.photoId},
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filters;
    final provider = mealPhotoReviewQueueProvider(filter);
    final queue = ref.watch(provider);
    final clients = queue.asData?.value.clients ?? const <String, String>{};
    final hasFilters =
        _clientId != null || _uploadDate != null || _status != null;
    return Scaffold(
      appBar: FitAppBar(
        title: 'Meal photo reviews',
        actions: [
          IconButton(
            tooltip: 'Refresh review queue',
            onPressed: queue.isLoading ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageList(
        listKey: ValueKey(filter),
        onRefresh: _refresh,
        children: [
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    OutlinedButton.icon(
                      onPressed: clients.isEmpty
                          ? null
                          : () => _chooseClient(clients),
                      icon: const Icon(Icons.people_outline_rounded),
                      label: Text(
                        _clientName ?? 'All clients',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _chooseDate,
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(
                        _uploadDate == null
                            ? 'Upload date'
                            : MaterialLocalizations.of(context)
                                  .formatMediumDate(_uploadDate!),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    for (final (status, label) in const [
                      (null, 'All statuses'),
                      (MealPhotoReviewStatus.pending, 'Pending'),
                      (MealPhotoReviewStatus.reviewed, 'Reviewed'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _status == status,
                        onSelected: (selected) {
                          if (selected) setState(() => _status = status);
                        },
                      ),
                  ],
                ),
                if (hasFilters)
                  TextButton(
                    onPressed: () => setState(() {
                      _clientId = _clientName = null;
                      _uploadDate = null;
                      _status = null;
                    }),
                    child: const Text('Clear filters'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          ...queue.when(
            skipLoadingOnRefresh: false,
            loading: () => const [
              FitLoadingState(label: 'Loading meal photo reviews'),
            ],
            error: (error, _) => [
              FitErrorState(
                title: 'Could not load meal photo reviews',
                message: mealPhotoReadError(error, assignedClient: false),
                onRetry: _refresh,
              ),
            ],
            data: (data) => [
              if (data.reviews.isEmpty)
                FitEmptyState(
                  icon: Icons.photo_library_outlined,
                  title: data.nextCursor != null
                      ? 'No matches in the photos loaded so far'
                      : hasFilters
                      ? 'No matching meal photos'
                      : 'No shared meal photos',
                  message: data.nextCursor != null
                      ? 'Load more photos to continue.'
                      : hasFilters
                      ? 'Choose a different filter or clear the filters.'
                      : 'Photos from your assigned clients appear here when they enable sharing.',
                ),
              if (data.reviews.isNotEmpty) ...[
                const SectionHeader(title: 'Oldest uploads first'),
                const SizedBox(height: AppSpacing.sm),
                FitCardColumn(
                  children: [
                    for (final review in data.reviews)
                      MealPhotoReviewRow(
                        key: ValueKey((review.clientId, review.photoId)),
                        review: review,
                        clientName: data.clients[review.clientId]!,
                        onOpenPhoto: () => unawaited(_openPhoto(review)),
                      ),
                  ],
                ),
              ],
              if (data.nextCursor != null)
                FitLoadMore(
                  label: 'Load more photos',
                  loading: data.loadingMore,
                  loadingLabel: 'Loading more photos',
                  onPressed: ref.read(provider.notifier).loadMore,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One client's meal photos, from the existing staff-only photo history. The
/// server checks assignment and consent on every request, and the list is
/// checked again when staff return to the app.
class StaffClientMealPhotosPage extends ConsumerStatefulWidget {
  const StaffClientMealPhotosPage({
    required this.clientId,
    required this.viewerId,
    this.clientName,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String? clientName;

  @override
  ConsumerState<StaffClientMealPhotosPage> createState() =>
      _StaffClientMealPhotosPageState();
}

class _StaffClientMealPhotosPageState
    extends ConsumerState<StaffClientMealPhotosPage> {
  late final AppLifecycleListener _lifecycle;

  MealPhotoHistoryTarget get _target =>
      (clientId: widget.clientId, viewerId: widget.viewerId);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          ref.invalidate(mealPhotoHistoryControllerProvider(_target)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = mealPhotoHistoryControllerProvider(_target);
    final name = widget.clientName?.trim() ?? '';
    Future<void> refresh() =>
        ref.refresh(provider.future).then<void>((_) {}, onError: (Object _) {});
    return Scaffold(
      appBar: FitAppBar(
        title: 'Meal photos',
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: ref.watch(provider).isLoading ? null : refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageScroll(
        onRefresh: refresh,
        children: [
          if (name.isNotEmpty) ...[
            SectionHeader(title: name),
            const SizedBox(height: AppSpacing.sm),
          ],
          MealPhotoHistorySection(
            target: _target,
            onOpenPhoto: (photoId) async {
              await context.pushNamed<void>(
                AppRoutes.assignedClientMealPhotoPreviewName,
                pathParameters: {'id': widget.clientId, 'photoId': photoId},
              );
              if (mounted) await refresh();
            },
          ),
        ],
      ),
    );
  }
}
