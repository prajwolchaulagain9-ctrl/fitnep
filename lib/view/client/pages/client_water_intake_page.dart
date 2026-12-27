import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/water_intake.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/client/water_intake.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../widgets/nepal_day_refresher.dart';
import '../widgets/water_bottle.dart';
import '../widgets/water_week_chart.dart';

/// The client's Water Tracker: today's bottle, adding and undoing water, and
/// the last seven days. A tap shows at once; the server then confirms the
/// total, the day and the time.
class ClientWaterIntakePage extends ConsumerStatefulWidget {
  const ClientWaterIntakePage({required this.clientId, super.key});

  final String clientId;

  static const quickAmounts = [250, 330, 500];
  static Key quickAddKey(int amountMl) => Key('water_quick_add_$amountMl');
  static const customKey = Key('water_custom_amount');
  static const undoKey = Key('water_undo_latest');
  static const retryKey = Key('water_retry_unsaved');
  static const dropKey = Key('water_drop_unsaved');
  static const totalKey = Key('water_total');

  @override
  ConsumerState<ClientWaterIntakePage> createState() =>
      _ClientWaterIntakePageState();
}

class _ClientWaterIntakePageState extends ConsumerState<ClientWaterIntakePage> {
  /// What the last tap did, shown under the total until the next one.
  String? _confirmation;

  WaterTracker get _tracker =>
      ref.read(waterTrackerProvider(widget.clientId).notifier);

  @override
  void initState() {
    super.initState();
    // Amounts already loaded for another page show at once and are brought up
    // to date here. A first load that is still running is shared.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_tracker.refreshIfStale());
    });
  }

  Future<void> _run(
    Future<({WaterChangeResult result, Object? error})> Function() change, {
    required String done,
    required String failed,
    required String action,
  }) async {
    setState(() => _confirmation = null);
    final (:result, :error) = await change();
    if (!mounted) return;
    switch (result) {
      case WaterChangeResult.saved:
        setState(() => _confirmation = done);
      case WaterChangeResult.ignored:
        break;
      case WaterChangeResult.refused:
        ScaffoldMessenger.of(context).showMessage(
          friendlyErrorMessage(error, action: action),
          tone: FitTone.danger,
        );
      case WaterChangeResult.unconfirmed:
        // An addition stays on the page as a notice with Try again.
        if (failed.isNotEmpty) {
          ScaffoldMessenger.of(context)
              .showMessage(failed, tone: FitTone.danger);
        }
    }
  }

  void _add(int amountMl) {
    if (ref.read(waterTrackerProvider(widget.clientId)).value?.canAdd != true) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    unawaited(
      _run(
        () => _tracker.add(amountMl),
        done: '${formatWater(amountMl)} added',
        failed: '',
        action: 'add your water',
      ),
    );
  }

  Future<void> _addCustom() async {
    final amount = await showFitSheet<int>(
      context,
      builder: (_) => const _CustomAmountSheet(),
    );
    if (amount != null && mounted) _add(amount);
  }

  Future<void> _pull() async {
    final updated = await _tracker.refresh();
    if (!updated && mounted) {
      ScaffoldMessenger.of(context).showMessage(
        'Your water could not be updated. Check your connection.',
        tone: FitTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = waterTrackerProvider(widget.clientId);
    final state = ref.watch(provider);
    return Scaffold(
      appBar: const FitAppBar(title: 'Water Tracker'),
      body: NepalDayRefresher(
        onRefresh: () => unawaited(_tracker.refresh()),
        child: state.when(
          loading: () => const FitLoadingState(label: 'Loading your water…'),
          error: (error, _) => FitErrorState(
            icon: Icons.water_drop_outlined,
            title: 'Could not load your water',
            message: friendlyErrorMessage(error, action: 'load your water'),
            onRetry: () => ref.invalidate(provider),
          ),
          data: (tracker) => FitPageList(
            onRefresh: _pull,
            children: [
              if (tracker.outdated) ...[
                FitNotice(
                  tone: FitTone.warning,
                  icon: Icons.cloud_off_outlined,
                  message: 'Not updated. These are the last loaded amounts.',
                  action: TextButton(
                    onPressed: _pull,
                    child: const Text('Try again'),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              _TodayCard(tracker: tracker, confirmation: _confirmation),
              const SizedBox(height: AppSpacing.md),
              if (tracker.unsaved case final unsaved?)
                _UnsavedNotice(
                  amountMl: unsaved.amountMl,
                  onRetry: () => unawaited(
                    _run(
                      _tracker.retryUnsaved,
                      done: '${formatWater(unsaved.amountMl)} added',
                      failed: 'Still no connection. Nothing was added twice.',
                      action: 'add your water',
                    ),
                  ),
                  onDrop: () => unawaited(_tracker.dropUnsaved()),
                )
              else
                _AddCard(
                  enabled: tracker.canAdd,
                  onAdd: _add,
                  onCustom: () => unawaited(_addCustom()),
                ),
              const SizedBox(height: AppSpacing.section),
              const SectionHeader(title: 'Last 7 days'),
              const SizedBox(height: AppSpacing.md),
              FitCard(child: WaterWeekChart(week: tracker.today.week)),
              const SizedBox(height: AppSpacing.section),
              _EntriesCard(
                tracker: tracker,
                onUndo: () => unawaited(
                  _run(
                    _tracker.undoLatest,
                    done: 'Last entry undone',
                    failed: 'The entry could not be undone. Try again.',
                    action: 'undo the entry',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.tracker, required this.confirmation});

  final WaterTrackerState tracker;
  final String? confirmation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final today = tracker.today;
    final total = tracker.shownTotalMl;
    final left = today.targetMl - total;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xs,
      children: [
        Text(
          formatWater(total),
          key: ClientWaterIntakePage.totalKey,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          left > 0
              ? 'of ${formatWater(today.targetMl)} · ${formatWater(left)} to go'
              : 'of ${formatWater(today.targetMl)} · target reached',
          style: theme.textTheme.titleSmall,
        ),
        Text(
          today.hasDietitianTarget
              ? 'Target set by your dietitian'
              : 'Default target, until your dietitian sets yours',
          style: muted,
        ),
        if (today.nextTargetMl case final next?)
          Text('From tomorrow: ${formatWater(next)}', style: muted),
        Text(_comparison(total - today.yesterdayByNowMl), style: muted),
        _Confirmation(busy: tracker.busy, message: confirmation),
      ],
    );
    return FitCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bottle = WaterBottle(progress: total / today.targetMl);
          final beside =
              constraints.maxWidth >=
              260 * MediaQuery.textScalerOf(context).scale(1);
          return beside
              ? Row(
                  spacing: AppSpacing.xl,
                  children: [
                    bottle,
                    Expanded(child: details),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    Center(child: bottle),
                    details,
                  ],
                );
        },
      ),
    );
  }

  static String _comparison(int difference) => difference == 0
      ? 'Same as yesterday at this time'
      : '${formatWater(difference.abs())} ${difference > 0 ? 'more' : 'less'} '
            'than yesterday at this time';
}

/// "250 ml added" with a check that pops in; its line is always reserved, so
/// the page never jumps.
class _Confirmation extends StatelessWidget {
  const _Confirmation({required this.busy, required this.message});

  final bool busy;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = busy ? 'Saving…' : message;
    final tone = fitToneColors(context, FitTone.success).foreground;
    return Semantics(
      liveRegion: true,
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.medium,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: .9, end: 1.0).animate(animation),
            alignment: Alignment.centerLeft,
            child: child,
          ),
        ),
        child: Row(
          key: ValueKey(text),
          spacing: AppSpacing.xs,
          children: [
            Icon(
              Icons.check_circle_rounded,
              size: AppSizes.iconSmall,
              color: busy || text == null ? Colors.transparent : tone,
            ),
            Expanded(
              child: Text(
                text ?? '',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: busy ? theme.colorScheme.onSurfaceVariant : tone,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddCard extends StatelessWidget {
  const _AddCard({
    required this.enabled,
    required this.onAdd,
    required this.onCustom,
  });

  final bool enabled;
  final ValueChanged<int> onAdd;
  final VoidCallback onCustom;

  /// What one quick button needs at normal text size.
  static const double _quickWidth = 90;

  @override
  Widget build(BuildContext context) => FitCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        Text('Add water', style: Theme.of(context).textTheme.titleMedium),
        LayoutBuilder(
          builder: (context, constraints) {
            final buttons = [
              for (final amount in ClientWaterIntakePage.quickAmounts)
                OutlinedButton(
                  key: ClientWaterIntakePage.quickAddKey(amount),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                  onPressed: enabled ? () => onAdd(amount) : null,
                  child: Text('+$amount ml', semanticsLabel: 'Add $amount ml'),
                ),
            ];
            final wide =
                constraints.maxWidth >=
                MediaQuery.textScalerOf(context).scale(_quickWidth) *
                    buttons.length;
            return Flex(
              direction: wide ? Axis.horizontal : Axis.vertical,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: wide
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.stretch,
              spacing: AppSpacing.sm,
              children: [
                for (final button in buttons)
                  wide ? Expanded(child: button) : button,
              ],
            );
          },
        ),
        FilledButton.icon(
          key: ClientWaterIntakePage.customKey,
          onPressed: enabled ? onCustom : null,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Custom amount'),
        ),
      ],
    ),
  );
}

class _UnsavedNotice extends StatelessWidget {
  const _UnsavedNotice({
    required this.amountMl,
    required this.onRetry,
    required this.onDrop,
  });

  final int amountMl;
  final VoidCallback onRetry;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) => FitNotice(
    tone: FitTone.warning,
    icon: Icons.cloud_off_outlined,
    liveRegion: true,
    title: '${formatWater(amountMl)} not saved',
    message:
        'FitNep could not confirm it. Check your connection and try again; '
        'it will not be added twice.',
    action: Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xxs,
        children: [
          FilledButton(
            key: ClientWaterIntakePage.retryKey,
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
          TextButton(
            key: ClientWaterIntakePage.dropKey,
            onPressed: onDrop,
            child: const Text('Do not add'),
          ),
        ],
      ),
    ),
  );
}

class _EntriesCard extends StatelessWidget {
  const _EntriesCard({required this.tracker, required this.onUndo});

  final WaterTrackerState tracker;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (final entry in tracker.today.entries.reversed)
        if (entry.id != tracker.undoing?.id) entry,
    ];
    return FitSettingsGroup(
      title: 'Today’s entries',
      children: [
        if (entries.isEmpty)
          const ListTile(title: Text('No water added yet today.')),
        for (final entry in entries)
          ListTile(
            leading: const IconBadge(
              icon: Icons.water_drop_outlined,
              tone: FitTone.info,
              size: AppSizes.badgeSmall,
            ),
            title: Text(formatWater(entry.amountMl)),
            subtitle: Text(formatTime(entry.nepalTime)),
            trailing: entry.id == tracker.today.latestEntryId
                ? TextButton(
                    key: ClientWaterIntakePage.undoKey,
                    onPressed: tracker.busy ? null : onUndo,
                    child: const Text('Undo'),
                  )
                : null,
          ),
      ],
    );
  }
}

class _CustomAmountSheet extends StatefulWidget {
  const _CustomAmountSheet();

  @override
  State<_CustomAmountSheet> createState() => _CustomAmountSheetState();
}

class _CustomAmountSheetState extends State<_CustomAmountSheet> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.of(context).pop(int.parse(_amount.text));
    }
  }

  @override
  Widget build(BuildContext context) => FitSheetBody(
    title: 'Custom amount',
    children: [
      Form(
        key: _form,
        child: TextFormField(
          controller: _amount,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(5),
          ],
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: 'Amount',
            suffixText: 'ml',
          ),
          validator: (value) {
            final amount = int.tryParse(value ?? '');
            return amount == null || amount < 1 || amount > maxWaterEntryMl
                ? 'Enter an amount between 1 and 10,000 ml.'
                : null;
          },
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
