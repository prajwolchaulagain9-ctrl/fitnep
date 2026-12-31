import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../model/nutrition/exchange_list.dart';
import '../../../../model/nutrition/food_alternative_approval.dart';
import '../../../../model/nutrition/food_catalogue_item.dart';
import '../../../../repo/authorization/authorization_repository.dart';
import '../../../../viewmodel/nutrition/food_alternatives.dart';
import '../../../../widgets/ui/fitnep_ui.dart';
import '../../../shared/motion_entrance.dart';
import 'alternative_controls.dart';

enum ExclusionScope {
  plan('Across this client’s plan'),
  food('For this original food'),
  list('Within an exchange list'),
  foodAndList('For this food within an exchange list');

  const ExclusionScope(this.label);
  final String label;
}

Future<void> showApprovalSettings(
  BuildContext context,
  WidgetRef ref, {
  required ApprovalChange change,
  AlternativeClient? client,
  FoodCatalogueItem? original,
  FoodCatalogueItem? alternative,
  String? originalLabel,
  String? alternativeLabel,
  ExchangeList? list,
  List<ExchangeList> exclusionLists = const [],
  bool revoke = false,
}) async {
  final message = await showAlternativeSheet<String>(
    context,
    ref,
    (context) => _ApprovalSettingsSheet(
      change: change,
      client: client,
      original: original,
      alternative: alternative,
      originalLabel: originalLabel,
      alternativeLabel: alternativeLabel,
      list: list,
      exclusionLists: exclusionLists,
      revoke: revoke,
    ),
    clientId: client?.id,
    dismissible: false,
  );
  if (context.mounted && message != null) {
    ScaffoldMessenger.of(context).showMessage(message, tone: FitTone.success);
  }
}

class _ApprovalSettingsSheet extends ConsumerStatefulWidget {
  const _ApprovalSettingsSheet({
    required this.change,
    this.client,
    this.original,
    this.alternative,
    this.originalLabel,
    this.alternativeLabel,
    this.list,
    this.exclusionLists = const [],
    this.revoke = false,
  });
  final ApprovalChange change;
  final AlternativeClient? client;
  final FoodCatalogueItem? original, alternative;
  final String? originalLabel, alternativeLabel;
  final ExchangeList? list;
  final List<ExchangeList> exclusionLists;
  final bool revoke;

  @override
  ConsumerState<_ApprovalSettingsSheet> createState() =>
      _ApprovalSettingsSheetState();
}

class _ApprovalSettingsSheetState
    extends ConsumerState<_ApprovalSettingsSheet> {
  final _note = TextEditingController();
  final _names = <String, String>{};
  final _formKey = GlobalKey<FormState>();
  ApprovalAudienceDraft? _draft;
  int? _draftRevision;
  bool _busy = false;
  bool _saving = false;
  bool _conflict = false;
  bool _showSelected = false;
  String? _error;
  late ExclusionScope _scope = widget.change.originalFoodId == null
      ? ExclusionScope.plan
      : ExclusionScope.food;
  String? _listId;

  bool get _clientExclusion =>
      widget.change.kind == FoodAlternativeApprovalKind.clientExclusion;
  bool get _settings => widget.change.kind.supportsAudience && !widget.revoke;
  bool get _pickScope => _clientExclusion && !widget.revoke;
  bool get _needsList =>
      _scope == ExclusionScope.list || _scope == ExclusionScope.foodAndList;

  ApprovalChange get _change => !_pickScope
      ? widget.change
      : (
          kind: widget.change.kind,
          clientId: widget.change.clientId,
          alternativeFoodId: widget.change.alternativeFoodId,
          originalFoodId:
              _scope == ExclusionScope.food ||
                  _scope == ExclusionScope.foodAndList
              ? widget.change.originalFoodId
              : null,
          exchangeListId: _needsList ? _listId : null,
        );

  String get _target =>
      (widget.change.kind == FoodAlternativeApprovalKind.exchangeListApproval
          ? widget.list?.name
          : null) ??
      widget.alternative?.name ??
      widget.alternativeLabel ??
      (widget.change.kind == FoodAlternativeApprovalKind.exchangeListApproval
          ? 'Unavailable exchange list'
          : 'Unavailable food');
  String get _clientName => widget.client?.name ?? 'this client';

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String _action(FoodAlternativeApproval? saved) =>
      switch (widget.change.kind) {
        FoodAlternativeApprovalKind.clientExclusion =>
          widget.revoke ? 'Remove exclusion' : 'Exclude for this client',
        FoodAlternativeApprovalKind.foodPairExclusion =>
          widget.revoke ? 'Remove block' : 'Block alternative',
        _ when widget.revoke => 'Revoke approval',
        _ when saved?.status == FoodAlternativeApprovalStatus.revoked =>
          'Reactivate approval',
        _ when saved != null => 'Save changes',
        FoodAlternativeApprovalKind.exchangeListApproval =>
          'Approve exchange list',
        _ => 'Approve alternative',
      };

  String _effect(FoodAlternativeApproval? saved) {
    if (widget.revoke) {
      return switch (widget.change.kind) {
        FoodAlternativeApprovalKind.foodApproval => 'Other approval sources, such as exchange lists, may still allow this swap.',
        FoodAlternativeApprovalKind.exchangeListApproval => 'This list will stop granting approval. Individual approvals and existing exclusions still apply.',
        _ => 'Removing this restriction lets existing approval rules apply. It does not create a new approval.',
      };
    }
    return switch (widget.change.kind) {
      FoodAlternativeApprovalKind.foodApproval =>
        'This approval applies in the direction shown.',
      FoodAlternativeApprovalKind.exchangeListApproval => 'Eligible foods in this list may be used as alternatives for one another. Existing exclusions still apply.',
      FoodAlternativeApprovalKind.foodPairExclusion => 'Blocks this direction for assigned clients, including swaps approved through an exchange list.',
      FoodAlternativeApprovalKind.clientExclusion =>
        'Restricts this alternative for $_clientName.\n${_scope.label}.',
    };
  }

  Future<void> _save(
    FoodAlternativeApproval? saved,
    ApprovalAudienceDraft? draft,
  ) async {
    if (_busy || _conflict || !_formKey.currentState!.validate()) return;
    if (draft?.valid == false || draft?.requiresObsoleteReview == true) return;
    final change = _change;
    final action = _action(saved);
    final audience = draft?.payload;
    final reselected = draft?.reselected.toList() ?? const <String>[];
    final note = _note.text.trim();
    final changes = ref.read(approvalChangesProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    final broadened =
        saved != null &&
        audience != null &&
        (audience.mode != draft!.original.mode ||
            audience.mode == FoodAlternativeAudienceMode.selectedOnly &&
                audience.clientIds.any(
                  (id) => !draft.original.clientIds.contains(id),
                ) ||
            audience.mode == FoodAlternativeAudienceMode.allExceptSelected &&
                draft.original.clientIds.any(
                  (id) => !audience.clientIds.contains(id),
                ));
    try {
      if (!_settings ||
          widget.list != null && (saved == null || !isActiveApproval(saved)) ||
          broadened ||
          draft?.replacingObsolete == true) {
        final approved = await confirmAction(
          context,
          title: '$action?',
          message: [
            _target,
            _effect(saved),
            if (_pickScope && _needsList)
              widget.exclusionLists
                  .singleWhere((list) => list.id == change.exchangeListId)
                  .name,
            if (_settings) audienceLabel(audience ?? saved?.audience),
            if (audience?.mode == FoodAlternativeAudienceMode.allClients) 'Includes future assigned clients. Existing exclusions still apply.',
            if (draft?.replacingObsolete == true)
              'Unavailable previous selections will be replaced.',
            'Applies to future swaps.',
          ].join('\n\n'),
          confirmLabel: action,
          destructive: widget.revoke && widget.change.kind.supportsAudience,
        );
        if (!mounted || !approved) return;
      }
      setState(() => _saving = true);
      await changes.save(
        change,
        saved: saved,
        audience: audience,
        reselected: reselected,
        reason: note.isEmpty ? null : note,
        revoke: widget.revoke,
      );
      if (mounted) {
        Navigator.pop(context, switch (change.kind) {
          FoodAlternativeApprovalKind.clientExclusion =>
            widget.revoke
                ? 'Client exclusion removed.'
                : 'Client exclusion saved.',
          FoodAlternativeApprovalKind.foodPairExclusion =>
            widget.revoke ? 'Block removed.' : 'Alternative blocked.',
          _ when widget.revoke => 'Approval revoked.',
          _ when saved == null => 'Approval saved.',
          _ => 'Approval settings updated.',
        });
      }
    } on AuthorizationRequestFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _conflict = error.statusCode == 409;
        _error = _conflict
            ? 'This approval or its client assignments changed. Review the latest settings before saving again.'
            : error.statusCode == 400 || error.statusCode == 404
            ? 'This change could not be saved. Check food availability and choose currently assigned clients.'
            : approvalError(error);
      });
    } catch (error) {
      if (mounted) setState(() => _error = approvalError(error));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final change = _change;
    final provider = approvalConfigurationProvider((
      clientId: change.clientId,
      kind: change.kind == FoodAlternativeApprovalKind.exchangeListApproval
          ? change.kind
          : null,
    ));
    if (change.clientId case final clientId?) {
      listenForClientDenial(ref, provider, clientId);
    }
    // Keep the mutation controller live while a confirmation or write is pending.
    ref.watch(approvalChangesProvider);
    final records = ref.watch(provider);
    final saved = records.asData?.value
        .where((record) => approvalChangeFor(record) == change)
        .firstOrNull;
    if (_settings &&
        !_busy &&
        !_conflict &&
        records.asData != null &&
        (_draft == null || _draftRevision != saved?.revision)) {
      if (_draft?.changed == true) {
        _conflict = true;
        _error = 'This approval changed. Review the latest settings before saving again.';
      } else {
        _draft = ApprovalAudienceDraft(saved, widget.client);
        _draftRevision = saved?.revision;
        _names.clear();
        if (widget.client case (id: final id, name: final String name)) {
          _names[id] = name;
        }
      }
    }
    final draft = _settings ? _draft : null;
    final action = _action(saved);
    final active = saved != null && isActiveApproval(saved);
    final available =
        widget.list?.isArchived != true &&
        (saved == null || isAvailableApproval(saved));
    final usable =
        records.asData != null && (widget.revoke ? active : available);
    final alreadyRestricted = !_settings && !widget.revoke && active;
    final unchanged = _settings && active && draft?.changed != true;
    return PopScope(
      canPop: !_busy,
      child: FitSheetBody(
        title: action,
        trailing: IconButton(
          tooltip: 'Close settings',
          onPressed: _busy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        footer: FilledButton.icon(
          key: const Key('alternative_save'),
          onPressed:
              _busy ||
                  _conflict ||
                  !usable ||
                  alreadyRestricted ||
                  unchanged ||
                  draft?.valid == false ||
                  draft?.requiresObsoleteReview == true ||
                  _pickScope && _needsList && _listId == null
              ? null
              : () => _save(saved, draft),
          icon: _saving
              ? const FitSpinner(semanticsLabel: 'Saving')
              : const Icon(Icons.check_rounded),
          label: Text(action),
        ),
        children: [
          Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.md,
              children: [
                if (widget.original != null &&
                    widget.alternative != null &&
                    _settings)
                  StandardFoodDetails(
                    foods: [widget.original!, widget.alternative!],
                  )
                else
                  Text(
                    widget.originalLabel == null ||
                            widget.change.kind ==
                                FoodAlternativeApprovalKind
                                    .exchangeListApproval ||
                            _clientExclusion && change.originalFoodId == null
                        ? _target
                        : '${widget.originalLabel} → $_target',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                Text(_effect(saved)),
                const Text('Applies to future swaps.'),
                if (records.isLoading)
                  const FitLoadingState(label: 'Loading saved settings…'),
                if (records.hasError)
                  FitInlineError(
                    message: approvalError(records.error),
                    onRetry: () => ref.invalidate(provider),
                  ),
                if (records.asData != null && !usable)
                  FitNotice(
                    tone: FitTone.warning,
                    message: widget.revoke
                        ? 'This setting is no longer active.'
                        : 'This approval cannot be activated while its food or exchange list is unavailable.',
                  ),
                if (alreadyRestricted)
                  const FitNotice(
                    tone: FitTone.neutral,
                    message:
                        'This restriction already applies in the chosen scope.',
                  ),
                if (draft != null && usable) _audience(draft),
                if (_pickScope) _scopeFields(),
                if (widget.revoke && _clientExclusion)
                  Text(switch ((change.originalFoodId, change.exchangeListId)) {
                    (null, null) => ExclusionScope.plan.label,
                    (_, null) => ExclusionScope.food.label,
                    (null, _) => widget.list?.name ?? ExclusionScope.list.label,
                    (_, _) =>
                      '${ExclusionScope.foodAndList.label} · ${widget.list?.name ?? 'Unavailable list'}',
                  }),
                if (_error case final error?)
                  FitNotice(
                    tone: FitTone.warning,
                    message: error,
                    liveRegion: true,
                    action: _conflict
                        ? TextButton(
                            onPressed: records.asData == null
                                ? null
                                : () => setState(() {
                                    _draft = null;
                                    _conflict = false;
                                    _error = null;
                                  }),
                            child: const Text('Review latest settings'),
                          )
                        : null,
                  ),
                ExpansionTile(
                  expansionAnimationStyle: alternativeExpansionStyle(context),
                  tilePadding: EdgeInsets.zero,
                  maintainState: true,
                  title: const Text('Add a private note'),
                  children: [
                    TextFormField(
                      controller: _note,
                      enabled: !_busy,
                      maxLength: 500,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Private note (optional)',
                      ),
                      validator: (value) => (value ?? '').trim().length > 500
                          ? 'Use up to 500 characters.'
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _scopeFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.md,
    children: [
      DropdownButtonFormField<ExclusionScope>(
        initialValue: _scope,
        isExpanded: true,
        itemHeight: null,
        isDense: false,
        decoration: const InputDecoration(
          labelText: 'Where should this apply?',
        ),
        items: [
          for (final scope in ExclusionScope.values)
            if (scope == ExclusionScope.plan ||
                scope == ExclusionScope.food &&
                    widget.change.originalFoodId != null ||
                scope == ExclusionScope.list &&
                    widget.exclusionLists.isNotEmpty ||
                scope == ExclusionScope.foodAndList &&
                    widget.exclusionLists.isNotEmpty &&
                    widget.change.originalFoodId != null)
              DropdownMenuItem(value: scope, child: Text(scope.label)),
        ],
        onChanged: _busy ? null : (scope) => setState(() => _scope = scope!),
      ),
      if (_needsList)
        DropdownButtonFormField<String>(
          initialValue: _listId,
          isExpanded: true,
          itemHeight: null,
          isDense: false,
          decoration: const InputDecoration(labelText: 'Exchange list'),
          items: [
            for (final list in widget.exclusionLists)
              DropdownMenuItem(value: list.id, child: Text(list.name)),
          ],
          onChanged: _busy ? null : (value) => setState(() => _listId = value),
        ),
    ],
  );

  Widget _audience(ApprovalAudienceDraft draft) {
    final obsolete = draft.original.obsoleteCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: widget.list == null
              ? 'Who can use this alternative?'
              : 'Who can use this list?',
        ),
        RadioGroup<FoodAlternativeAudienceMode>(
          groupValue: draft.mode,
          onChanged: (mode) async {
            if (_busy || mode == null || mode == draft.mode) return;
            if (draft.selected.isNotEmpty &&
                mode != FoodAlternativeAudienceMode.allClients &&
                !await confirmAction(
                  context,
                  title: 'Change how selected clients are used?',
                  message:
                      'Choose clients again for ${audienceModeLabel(mode).toLowerCase()}.',
                  confirmLabel: 'Change mode',
                )) {
              return;
            }
            if (mounted && !_busy) {
              setState(() {
                draft.chooseMode(mode);
                _showSelected = false;
              });
            }
          },
          child: Column(
            children: [
              for (final mode in FoodAlternativeAudienceMode.values)
                RadioListTile<FoodAlternativeAudienceMode>(
                  value: mode,
                  enabled: !_busy,
                  contentPadding: EdgeInsets.zero,
                  title: Text(audienceModeLabel(mode)),
                  subtitle: Text(switch (mode) {
                    FoodAlternativeAudienceMode.allClients =>
                      'Includes clients assigned in the future.',
                    FoodAlternativeAudienceMode.allExceptSelected =>
                      'Choose clients to leave out.',
                    FoodAlternativeAudienceMode.selectedOnly =>
                      'Only the clients you choose receive this approval.',
                  }),
                ),
            ],
          ),
        ),
        if (obsolete > 0)
          FitNotice(
            tone: FitTone.warning,
            message:
                '$obsolete previous ${obsolete == 1 ? 'selection requires' : 'selections require'} review.',
            action: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Replace unavailable selections'),
              subtitle: const Text(
                'Search and deliberately select any client whose assignment has changed.',
              ),
              value: draft.replacingObsolete,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => draft.replacingObsolete = value!),
            ),
          ),
        MotionSize(
          child: draft.mode == FoodAlternativeAudienceMode.allClients
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${draft.selected.length} of ${FoodAlternativeAudience.maxClients} selected',
                      ),
                      subtitle: draft.selected.isEmpty
                          ? const Text('Choose at least one client.')
                          : null,
                      trailing: draft.selected.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Review selected clients',
                              onPressed: _busy
                                  ? null
                                  : () => setState(
                                      () => _showSelected = !_showSelected,
                                    ),
                              icon: Icon(
                                _showSelected
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                              ),
                            ),
                    ),
                    if (_showSelected) ...[
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        children: [
                          for (final id in draft.selected)
                            if (_names[id] case final name?)
                              InputChip(
                                label: Text(name),
                                onDeleted: _busy
                                    ? null
                                    : () => setState(
                                        () => draft.toggle(id, false),
                                      ),
                              ),
                        ],
                      ),
                      if (draft.selected.any((id) => !_names.containsKey(id)))
                        const Text(
                          'Search for a saved client to review their name or remove them.',
                        ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                draft.selected.clear();
                                draft.reselected.clear();
                              }),
                        child: const Text('Clear selection'),
                      ),
                    ],
                    AlternativeClientSearch(
                      enabled: !_busy,
                      row: (client) {
                        // Labels only come from the currently authorized directory.
                        if (draft.selected.contains(client.id)) {
                          _names[client.id] = client.fullName;
                        }
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(client.fullName),
                          value: draft.selected.contains(client.id),
                          onChanged: _busy
                              ? null
                              : (value) {
                                  setState(() {
                                    _names[client.id] = client.fullName;
                                    if (!draft.toggle(client.id, value!)) {
                                      ScaffoldMessenger.of(context).showMessage(
                                        'You can select up to 100 clients.',
                                        tone: FitTone.warning,
                                      );
                                    }
                                  });
                                },
                        );
                      },
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
