import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/diet_plan.dart';
import '../../../model/authorization/plan_review.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/authorization/plan_review_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// Reviewers and dietitians discuss a plan before it is delivered. Comments
/// target a day or a meal and are never returned to the client endpoints.
class PlanCommentsSection extends ConsumerStatefulWidget {
  const PlanCommentsSection({required this.planId, super.key});

  final String planId;

  @override
  ConsumerState<PlanCommentsSection> createState() =>
      _PlanCommentsSectionState();
}

class _PlanCommentsSectionState extends ConsumerState<PlanCommentsSection> {
  final _body = TextEditingController();
  int _day = 1;
  String _meal = '';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _body.text.trim();
    if (text.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(authorizationRepositoryProvider)
          .addPlanComment(
            widget.planId,
            day: _day,
            meal: _meal.isEmpty ? null : _meal,
            body: text,
          );
      if (mounted) {
        _body.clear();
        ref.invalidate(planCommentsProvider(widget.planId));
      }
    } catch (failure) {
      if (mounted) {
        setState(
          () =>
              _error = friendlyErrorMessage(failure, action: 'add the comment'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resolve(PlanComment comment) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(authorizationRepositoryProvider)
          .resolvePlanComment(widget.planId, comment.id);
      if (mounted) ref.invalidate(planCommentsProvider(widget.planId));
    } catch (failure) {
      if (mounted) {
        setState(
          () => _error = friendlyErrorMessage(
            failure,
            action: 'resolve the comment',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final discussion = ref.watch(planCommentsProvider(widget.planId));
    final meals = discussion.value?.mealsByDay[_day] ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            const IconBadge(icon: Icons.forum_outlined),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Plan comments', style: theme.textTheme.titleMedium),
                  Text(
                    'Only the assigned care team can read these comments.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (discussion.value?.canAdd == true)
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 150,
                      child: DropdownButtonFormField<int>(
                        key: const Key('plan_comment_day'),
                        isExpanded: true,
                        initialValue: _day,
                        decoration: const InputDecoration(
                          labelText: 'Plan day',
                        ),
                        items: [
                          for (var day = 1; day <= DietPlanDay.count; day++)
                            DropdownMenuItem(
                              value: day,
                              child: Text('Day $day'),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (day) => setState(() {
                                _day = day ?? 1;
                                _meal = '';
                              }),
                      ),
                    ),
                    SizedBox(
                      width: 200,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('plan_comment_meal_$_day'),
                        isExpanded: true,
                        initialValue: meals.contains(_meal) ? _meal : '',
                        decoration: const InputDecoration(labelText: 'Meal'),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Whole day'),
                          ),
                          for (final meal in meals)
                            DropdownMenuItem(
                              value: meal,
                              child: Text(
                                meal,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (meal) => setState(() => _meal = meal ?? ''),
                      ),
                    ),
                  ],
                ),
                TextField(
                  key: const Key('plan_comment_field'),
                  controller: _body,
                  enabled: !_saving,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: 'Comment',
                    hintText: 'Ask a question or describe the change needed.',
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    key: const Key('plan_comment_send'),
                    onPressed: _saving
                        ? null
                        : () {
                            if (!meals.contains(_meal)) _meal = '';
                            _send();
                          },
                    icon: const Icon(Icons.send_outlined),
                    label: Text(_saving ? 'Sending…' : 'Add comment'),
                  ),
                ),
              ],
            ),
          ),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        discussion.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => FitErrorState(
            title: 'Could not load comments',
            message: friendlyErrorMessage(
              error,
              action: 'load the plan comments',
            ),
            onRetry: () => ref.invalidate(planCommentsProvider(widget.planId)),
          ),
          data: (data) => data.comments.isEmpty
              ? FitCard(
                  key: const Key('plan_comments_empty'),
                  child: Text(
                    'No comments yet.',
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    for (final comment in data.comments)
                      _CommentCard(
                        comment: comment,
                        onResolve: _saving ? null : () => _resolve(comment),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _CommentCard extends StatelessWidget {
  const _CommentCard({required this.comment, required this.onResolve});

  final PlanComment comment;
  final VoidCallback? onResolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final created = comment.createdAt == null
        ? 'Time unavailable'
        : DateFormat.yMMMd().add_jm().format(comment.createdAt!.toLocal());
    return FitCard(
      key: ValueKey('plan_comment_${comment.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(label: comment.targetLabel, tone: FitTone.info),
              StatusChip(
                label: comment.resolved ? 'Resolved' : 'Open',
                tone: comment.resolved ? FitTone.success : FitTone.warning,
              ),
            ],
          ),
          Text(comment.body, style: theme.textTheme.bodyMedium),
          Text(
            '${comment.authorName} • $created',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (comment.resolved)
            Text(
              comment.resolvedByName == null
                  ? 'Marked as resolved.'
                  : 'Resolved by ${comment.resolvedByName}.',
              style: theme.textTheme.bodySmall,
            )
          else
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: ValueKey('resolve_plan_comment_${comment.id}'),
                onPressed: onResolve,
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Mark resolved'),
              ),
            ),
        ],
      ),
    );
  }
}
