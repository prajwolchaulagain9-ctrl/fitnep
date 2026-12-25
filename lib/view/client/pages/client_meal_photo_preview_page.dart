import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/client/meal_photo_review.dart';
import '../../../viewmodel/client/meal_photo_feedback_controller.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/photo_preview.dart';
import '../../staff/widgets/meal_photo_feedback_form.dart';
import '../widgets/meal_photo_feedback_card.dart';

class ClientMealPhotoPreviewPage extends ConsumerStatefulWidget {
  const ClientMealPhotoPreviewPage({
    required this.clientId,
    required this.viewerId,
    required this.photoId,
    this.fromSupportChat = false,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String photoId;
  final bool fromSupportChat;

  @override
  ConsumerState<ClientMealPhotoPreviewPage> createState() =>
      _MealPhotoPreviewPageState();
}

class _MealPhotoPreviewPageState
    extends ConsumerState<ClientMealPhotoPreviewPage> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;

  bool get _assignedClient => widget.viewerId != widget.clientId;
  MealPhotoPreviewTarget get _target => (
    clientId: widget.clientId,
    viewerId: widget.viewerId,
    photoId: widget.photoId,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (ModalRoute.isCurrentOf(context) ?? true) unawaited(_refresh());
      },
    );
    if (_assignedClient) {
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _recheckAccess(),
      );
    }
  }

  Future<void> _refresh() async {
    final photo = mealPhotoPreviewProvider(_target);
    if (ref.read(photo).hasError) ref.invalidate(photo);
    await Future.wait<void>([
      ref.read(photo.notifier).recheckAccess(),
      ref
          .refresh(mealPhotoFeedbackProvider(_target).future)
          .then<void>((_) {}, onError: (Object _) {}),
    ]);
  }

  void _recheckAccess() {
    if (!_assignedClient ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(
      ref.read(mealPhotoPreviewProvider(_target).notifier).recheckAccess(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = mealPhotoPreviewProvider(_target);
    void retry() {
      ref.invalidate(provider);
      ref.invalidate(mealPhotoFeedbackProvider(_target));
    }

    return Scaffold(
      appBar: FitAppBar(
        title: 'Meal photo',
        actions: [
          IconButton(
            tooltip: 'Refresh photo and feedback',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ref
          .watch(provider)
          .when(
            skipLoadingOnRefresh: false,
            loading: () =>
                const FitLoadingState(label: 'Loading photo preview'),
            error: (error, _) => FitErrorState(
              title: 'Could not open this photo',
              message: mealPhotoReadError(
                error,
                assignedClient: _assignedClient,
              ),
              onRetry: retry,
            ),
            data: (bytes) => FitPageScroll(
              onRefresh: _refresh,
              children: [
                PhotoPreview(
                  key: ObjectKey(bytes),
                  bytes: bytes,
                  semanticLabel: 'Uploaded meal photo',
                  onRetry: retry,
                ),
                const SizedBox(height: AppSpacing.md),
                _PhotoFeedback(
                  target: _target,
                  fromSupportChat: widget.fromSupportChat,
                ),
              ],
            ),
          ),
    );
  }
}

class _PhotoFeedback extends ConsumerWidget {
  const _PhotoFeedback({required this.target, required this.fromSupportChat});

  final MealPhotoPreviewTarget target;
  final bool fromSupportChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = target.viewerId != target.clientId;
    final provider = mealPhotoFeedbackProvider(target);
    return ref
        .watch(provider)
        .when(
          loading: () => const FitLoadingState(label: 'Loading feedback'),
          error: (error, _) => FitInlineError(
            title: 'Could not load feedback',
            message: mealPhotoReadError(error, assignedClient: staff),
            onRetry: () => ref.invalidate(provider),
          ),
          data: (review) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: [
              if (review?.feedback != null)
                MealPhotoFeedbackCard(review: review!, showMeal: true)
              else if (staff &&
                  review?.status == MealPhotoReviewStatus.pending) ...[
                if (review?.meal case final meal?)
                  Text(
                    '${mealPhotoTitle(meal)} · ${MaterialLocalizations.of(context).formatFullDate(DateTime.parse(meal.scheduledDate))}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                MealPhotoFeedbackForm(target: target),
              ] else if (staff)
                const Text('Reviewed'),
              if (staff)
                OutlinedButton.icon(
                  onPressed: () {
                    if (fromSupportChat && context.canPop()) {
                      context.pop();
                    } else {
                      context.push<void>(
                        AppRoutes.staffClientChat(target.clientId),
                      );
                    }
                  },
                  icon: const Icon(Icons.medical_services_outlined),
                  label: Text(
                    fromSupportChat
                        ? 'Back to Support Chat'
                        : 'Open Support Chat to escalate',
                  ),
                ),
            ],
          ),
        );
  }
}
