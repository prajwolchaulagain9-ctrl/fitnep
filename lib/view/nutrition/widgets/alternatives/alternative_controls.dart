import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../../../model/authorization/assigned_client.dart';
import '../../../../model/nutrition/diet_plan_food.dart' show formatFoodNumber;
import '../../../../model/nutrition/exchange_list.dart';
import '../../../../model/nutrition/food_alternative_approval.dart';
import '../../../../model/nutrition/food_catalogue_item.dart';
import '../../../../viewmodel/authorization/authorization_refresh.dart';
import '../../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../../widgets/ui/fitnep_ui.dart';
import '../../../routes/route_access_gate.dart';

String audienceModeLabel(FoodAlternativeAudienceMode mode) => switch (mode) {
  FoodAlternativeAudienceMode.allClients => 'All assigned clients',
  FoodAlternativeAudienceMode.allExceptSelected =>
    'All except selected clients',
  FoodAlternativeAudienceMode.selectedOnly => 'Selected clients only',
};

String audienceLabel(FoodAlternativeAudience? audience) {
  final count = audience?.selectionCount ?? 0;
  return switch (audience?.mode) {
    FoodAlternativeAudienceMode.allExceptSelected =>
      'All except $count ${count == 1 ? 'client' : 'clients'}',
    FoodAlternativeAudienceMode.selectedOnly =>
      '$count selected ${count == 1 ? 'client' : 'clients'}',
    _ => 'All clients',
  };
}

String approvalStatus(FoodAlternativeApproval? approval, {ExchangeList? list}) {
  if (list?.isArchived == true ||
      approval?.exchangeListStatus == ApprovalExchangeListStatus.archived &&
          approval?.relationship.kind ==
              FoodAlternativeApprovalKind.exchangeListApproval) {
    return 'Archived';
  }
  if (approval == null) return 'Planning only';
  if (!isAvailableApproval(approval)) return 'Unavailable';
  if (!isActiveApproval(approval)) {
    return switch (approval.relationship.kind) {
      FoodAlternativeApprovalKind.clientExclusion => 'Exclusion removed',
      FoodAlternativeApprovalKind.foodPairExclusion => 'Block removed',
      _ => 'Revoked',
    };
  }
  return switch (approval.relationship.kind) {
    FoodAlternativeApprovalKind.clientExclusion => 'Manually excluded',
    FoodAlternativeApprovalKind.foodPairExclusion => 'Blocked',
    _ => audienceLabel(approval.audience),
  };
}

String decisionLabel(FoodAlternativeClientDecision decision) =>
    decision.approved
    ? 'Approved for this client'
    : switch (decision.reason) {
        FoodAlternativeDecisionReason.assignmentUnavailable =>
          'Assignment unavailable',
        FoodAlternativeDecisionReason.foodUnavailable => 'Food unavailable',
        FoodAlternativeDecisionReason.clientExclusion => 'Manually excluded',
        FoodAlternativeDecisionReason.foodPairExclusion =>
          'Blocked for this food',
        FoodAlternativeDecisionReason.audienceRestricted =>
          'Outside the approval audience',
        _ => 'No active approval',
      };

String approvalError(Object? error) {
  if (alternativeAccessDenied(error)) {
    return 'Access has changed. Refresh and choose a currently assigned client.';
  }
  return 'Could not complete the request. Check your connection or try again.';
}

IconData alternativeFoodIcon(ExchangeFoodGroup? group) => switch (group) {
  ExchangeFoodGroup.fruits => Icons.apple_outlined,
  ExchangeFoodGroup.vegetables => Icons.eco_outlined,
  ExchangeFoodGroup.cerealsGrains => Icons.grass_rounded,
  ExchangeFoodGroup.milkDairy => Icons.local_drink_outlined,
  _ => Icons.restaurant_outlined,
};

String standardPortion(FoodCatalogueItem food) {
  final amount = formatFoodNumber(food.standardPortionSize);
  final calories = food.caloriesKcal;
  final energy = calories == null
      ? 'Calories unavailable'
      : '${formatFoodNumber(calories)} kcal';
  return '$amount ${food.standardPortionUnit} · $energy';
}

class StandardFoodDetails extends StatelessWidget {
  const StandardFoodDetails({required this.foods, super.key});
  final List<FoodCatalogueItem> foods;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget portion(FoodCatalogueItem food) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xxs,
      children: [
        Text(food.name, style: theme.textTheme.titleMedium),
        Text(standardPortion(food), style: theme.textTheme.bodyMedium),
      ],
    );
    String grams(double? value) =>
        value == null ? 'Unavailable' : '${formatFoodNumber(value)} g';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Standard portions', style: theme.textTheme.labelMedium),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, constraints) {
            if (foods.length == 1) return portion(foods.single);
            final arrow = Icon(
              Icons.arrow_forward_rounded,
              color: theme.colorScheme.primary,
              semanticLabel: 'can be replaced by',
            );
            if (constraints.maxWidth >= 420 &&
                MediaQuery.textScalerOf(context).scale(14) < 21) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.md,
                children: [
                  Expanded(child: portion(foods.first)),
                  arrow,
                  Expanded(child: portion(foods.last)),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.sm,
              children: [
                portion(foods.first),
                const Icon(
                  Icons.arrow_downward_rounded,
                  semanticLabel: 'can be replaced by',
                ),
                portion(foods.last),
              ],
            );
          },
        ),
        ExpansionTile(
          expansionAnimationStyle: alternativeExpansionStyle(context),
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(
            foods.length > 1 ? 'Compare nutrition' : 'Nutrition details',
          ),
          children: [
            for (final food in foods)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: foods.length > 1 ? Text(food.name) : null,
                subtitle: Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.xs,
                  children: [
                    Text('Protein ${grams(food.proteinGrams)}'),
                    Text('Carbohydrates ${grams(food.carbohydrateGrams)}'),
                    Text('Fat ${grams(food.fatGrams)}'),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class AlternativeViewingFor extends ConsumerWidget {
  const AlternativeViewingFor({
    required this.client,
    required this.onChanged,
    super.key,
  });
  final AlternativeClient? client;
  final ValueChanged<AlternativeClient?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FitPanelTile(
    title: client == null
        ? 'General settings'
        : client!.name ?? 'Selected client',
    details: const [Text('Viewing for')],
    leading: const Icon(Icons.person_outline_rounded),
    trailing: const Icon(Icons.expand_more_rounded),
    onTap: () async {
      final picked = await showAlternativeSheet<({AlternativeClient? client})>(
        context,
        ref,
        (context) => FitSheetBody(
          title: 'Viewing for',
          children: [
            ListTile(
              leading: const Icon(Icons.people_outline_rounded),
              title: const Text('General settings'),
              selected: client == null,
              onTap: () =>
                  Navigator.pop(context, (client: null as AlternativeClient?)),
            ),
            AlternativeClientSearch(
              row: (candidate) => ListTile(
                title: Text(candidate.fullName),
                selected: candidate.id == client?.id,
                onTap: () => Navigator.pop(context, (
                  client: (
                    id: candidate.id,
                    name: candidate.fullName,
                  ) as AlternativeClient?,
                )),
              ),
            ),
          ],
        ),
      );
      if (!context.mounted || picked == null) return;
      if (picked.client case final selected?) {
        ref.read(alternativeClientAccessProvider.notifier).allow(selected.id);
      }
      onChanged(picked.client);
    },
  );
}

class AlternativeClientSearch extends ConsumerStatefulWidget {
  const AlternativeClientSearch({
    required this.row,
    this.enabled = true,
    super.key,
  });
  final Widget Function(AssignedClient) row;
  final bool enabled;

  @override
  ConsumerState<AlternativeClientSearch> createState() =>
      _AlternativeClientSearchState();
}

class _AlternativeClientSearchState
    extends ConsumerState<AlternativeClientSearch> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool _searching = false;

  void _search() {
    _debounce?.cancel();
    setState(() {
      _query = _controller.text.trim();
      _searching = false;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = alternativeClientDirectoryProvider(_query);
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final page = state.asData?.value;
    final clients = page?.clients ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitSearchField(
          controller: _controller,
          label: 'Search assigned clients',
          hint: 'Client name',
          onChanged: (_) {
            _debounce?.cancel();
            setState(() => _searching = true);
            _debounce = Timer(const Duration(milliseconds: 250), _search);
          },
          onSubmitted: (_) => _search(),
          onClear: _search,
        ),
        if (_searching || state.isLoading)
          const FitLoadingState(label: 'Finding assigned clients…')
        else if (state.hasError)
          FitInlineError(
            message: approvalError(state.error),
            onRetry: () => ref.invalidate(provider),
          )
        else ...[
          if (clients.isEmpty && page?.nextCursor == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                _query.isEmpty
                    ? 'No currently assigned clients.'
                    : 'No clients match this search.',
              ),
            ),
          for (final client in clients)
            IgnorePointer(ignoring: !widget.enabled, child: widget.row(client)),
          if (page?.moreError != null)
            FitInlineError(
              message: approvalError(page?.moreError),
              onRetry: controller.loadMore,
            ),
          if (page?.loadingMore == true)
            const AlternativeProgress(label: 'Loading more clients')
          else if (page?.nextCursor != null && page?.moreError == null)
            TextButton(
              onPressed: widget.enabled ? controller.loadMore : null,
              child: const Text('Load more clients'),
            ),
        ],
      ],
    );
  }
}

/// Drop a denied context before rebuilding private UI for any client.
void watchAlternativeClient(
  WidgetRef ref,
  BuildContext context,
  AlternativeClient? client,
  ValueChanged<AlternativeClient?> onChanged,
) {
  if (client == null) return;
  void clear() {
    if (!context.mounted) return;
    onChanged(null);
    ScaffoldMessenger.of(context).showMessage(
      'This client is no longer available in your assigned clients.',
      tone: FitTone.warning,
    );
  }

  ref.listen(alternativeClientAccessProvider, (previous, next) {
    if (previous?.contains(client.id) != true && next.contains(client.id)) {
      clear();
    }
  });
  if (ref.watch(alternativeClientAccessProvider).contains(client.id)) {
    WidgetsBinding.instance.addPostFrameCallback((_) => clear());
  }
}

void listenForClientDenial<T>(
  WidgetRef ref,
  ProviderListenable<AsyncValue<T>> provider,
  String clientId,
) {
  ref.listen(provider, (_, next) {
    if (alternativeAccessDenied(next.error)) {
      ref.read(alternativeClientAccessProvider.notifier).deny(clientId);
    }
  });
  if (alternativeAccessDenied(ref.read(provider).error)) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.context.mounted) {
        ref.read(alternativeClientAccessProvider.notifier).deny(clientId);
      }
    });
  }
}

/// Prevent a sheet on the Navigator from outliving its authorized page.
Future<T?> showAlternativeSheet<T>(
  BuildContext context,
  WidgetRef ref,
  WidgetBuilder builder, {
  String? clientId,
  bool dismissible = true,
}) {
  final epoch = ref.read(authorizationEpochProvider);
  final owner = ref.read(routeSessionProvider).asData?.value?.uid;
  return showFitSheet<T>(
    context,
    dismissible: dismissible,
    builder: (_) => Consumer(
      builder: (sheetContext, sheetRef, _) {
        final session = sheetRef.watch(routeSessionProvider).asData?.value;
        final ended =
            (owner != null && session?.uid != owner) ||
            sheetRef.watch(authorizationEpochProvider) != epoch ||
            !context.mounted ||
            (clientId != null &&
                sheetRef
                    .watch(alternativeClientAccessProvider)
                    .contains(clientId));
        if (!ended) return builder(sheetContext);
        final route = ModalRoute.of(sheetContext);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (sheetContext.mounted && route?.isActive == true) {
            Navigator.of(sheetContext).removeRoute(route!);
          }
        });
        return const SizedBox.shrink();
      },
    ),
  );
}

AnimationStyle alternativeExpansionStyle(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: AppMotion.medium,
        curve: AppMotion.easeOut,
      );

class AlternativeProgress extends StatelessWidget {
  const AlternativeProgress({required this.label, super.key});
  final String label;

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Semantics(liveRegion: true, child: Text(label))
      : LinearProgressIndicator(semanticsLabel: label);
}
