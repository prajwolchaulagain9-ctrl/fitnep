import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../repo/authorization/published_diet_plan_cache.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../viewmodel/client/offline_published_plan.dart';
import '../../../viewmodel/shared/connection_status.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../authorization/widgets/client_plan_card.dart';
import 'client_bottom_navigation.dart';
import 'client_dashboard_cards.dart';
import 'client_plan_content.dart';
import 'meal_photo_queue_card.dart';
import '../../shared/top_back_button.dart';

class SavedPlanFallback extends ConsumerWidget {
  const SavedPlanFallback({
    super.key,
    required this.child,
    required this.onReconnect,
    this.embedded = false,
    this.accountAction,
  });

  final Widget child;
  final VoidCallback onReconnect;
  final bool embedded;
  final Widget? accountAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authenticationStateProvider).asData?.value?.uid;
    if (uid == null) return child;
    final saved = ref.watch(offlinePublishedPlanProvider(uid)).asData?.value;
    if (saved == null) return child;

    final content = _SavedPlanView(
      key: ValueKey((uid, saved.plan.id, saved.plan.version)),
      uid: uid,
      saved: saved,
      onReconnect: onReconnect,
      accountAction: accountAction,
    );
    if (embedded) return content;
    final screen = Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(ClientTab.plan.label),
        actions: const [TopBackButton()],
      ),
      body: content,
    );
    if (Navigator.maybeOf(context) != null) return screen;
    // Startup can show the saved copy before the app router is mounted.
    return Navigator(
      pages: [MaterialPage(child: screen)],
      onDidRemovePage: (_) {},
    );
  }
}

class _SavedPlanView extends ConsumerStatefulWidget {
  const _SavedPlanView({
    required this.uid,
    super.key,
    required this.saved,
    required this.onReconnect,
    this.accountAction,
  });

  final String uid;
  final SavedPublishedDietPlan saved;
  final VoidCallback onReconnect;
  final Widget? accountAction;

  @override
  ConsumerState<_SavedPlanView> createState() => _SavedPlanViewState();
}

class _SavedPlanViewState extends ConsumerState<_SavedPlanView> {
  late final Timer _reconnectTimer;
  bool _checking = false;
  bool _showMeals = false;

  @override
  void initState() {
    super.initState();
    _reconnectTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _probe(),
    );
  }

  Future<void> _probe() async {
    if (_checking ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _checking = true;
    try {
      final probe = ref.read(connectionProbeProvider);
      if (await probe().timeout(const Duration(seconds: 12)) && mounted) {
        widget.onReconnect();
      }
    } catch (_) {
      // The saved copy stays visible while the service is unreachable.
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    _reconnectTimer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final savedTime = DateFormat.yMMMd().add_jm().format(
      widget.saved.savedAt.toLocal(),
    );
    return ClientPlanContent(
      child: ListView(
        padding: ClientPlanContent.padding,
        children: [
          FitCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    const IconBadge(
                      icon: Icons.cloud_off_outlined,
                      tone: FitTone.warning,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(
                            'Saved copy',
                            style: theme.textTheme.titleMedium,
                          ),
                          Text('Last saved $savedTime', style: secondary),
                        ],
                      ),
                    ),
                  ],
                ),
                Text(
                  'Your plan refreshes when FitNep reconnects.',
                  style: secondary,
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: widget.onReconnect,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Try again'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_showMeals) ...[
            OutlinedButton.icon(
              onPressed: () => setState(() => _showMeals = false),
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Back to My Plan'),
            ),
            const SizedBox(height: 12),
            MealPhotoQueueCard(clientId: widget.uid),
            FitCard(
              child: ClientDailyMeals(
                clientId: widget.uid,
                savedPlan: widget.saved,
              ),
            ),
          ] else ...[
            if (widget.saved.plan.scheduleDays.isNotEmpty &&
                (widget.saved.plan.publishedAt != null ||
                    widget.saved.plan.createdAt != null)) ...[
              ClientMealsShortcut(
                onTap: () => setState(() => _showMeals = true),
              ),
              const SizedBox(height: 12),
            ],
            ClientPlanCard(plan: widget.saved.plan),
          ],
          if (widget.accountAction case final action?) ...[
            const SizedBox(height: 12),
            action,
          ],
        ],
      ),
    );
  }
}
