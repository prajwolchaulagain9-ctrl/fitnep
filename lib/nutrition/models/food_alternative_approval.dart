import 'exchange_list.dart';

enum FoodAlternativeApprovalKind {
  foodApproval('food_approval'),
  exchangeListApproval('exchange_list_approval'),
  foodPairExclusion('food_pair_exclusion'),
  clientExclusion('client_exclusion');

  const FoodAlternativeApprovalKind(this.apiName);
  final String apiName;

  bool get supportsAudience =>
      this == foodApproval || this == exchangeListApproval;
}

enum FoodAlternativeApprovalStatus { active, revoked }

enum ApprovalExchangeListStatus { active, archived, unavailable }

enum FoodAlternativeAudienceMode {
  allClients('all_clients'),
  allExceptSelected('all_except_selected'),
  selectedOnly('selected_only');

  const FoodAlternativeAudienceMode(this.apiName);
  final String apiName;
}

class FoodAlternativeAudience {
  const FoodAlternativeAudience._(
    this.mode,
    this.clientIds,
    this._selectionCount,
    this._obsoleteCount,
  );

  static const maxClients = 100;
  static const allClients = FoodAlternativeAudience._(
    FoodAlternativeAudienceMode.allClients,
    [],
    null,
    null,
  );

  factory FoodAlternativeAudience({
    required FoodAlternativeAudienceMode mode,
    Iterable<String> clientIds = const [],
  }) => FoodAlternativeAudience._read({
    'audience_mode': mode.apiName,
    'audience_client_ids': clientIds.toList(),
  }, FoodAlternativeApprovalKind.foodApproval)!;

  final FoodAlternativeAudienceMode mode;
  final List<String> clientIds;
  final int? _selectionCount;
  final int? _obsoleteCount;

  int get selectionCount => _selectionCount ?? clientIds.length;
  int get obsoleteCount => _obsoleteCount ?? 0;

  static FoodAlternativeAudience? _read(
    Map<String, dynamic> json,
    FoodAlternativeApprovalKind kind,
  ) {
    final hasCounts =
        json.containsKey('audience_selection_count') ||
        json.containsKey('audience_obsolete_count');
    if (!hasCounts &&
        !json.containsKey('audience_mode') &&
        !json.containsKey('audience_client_ids')) {
      return null;
    }
    final mode = FoodAlternativeAudienceMode.values.firstWhere(
      (mode) => mode.apiName == json['audience_mode'],
      orElse: () => throw const FormatException('Invalid approval audience.'),
    );
    final ids = json['audience_client_ids'];
    if (!kind.supportsAudience || ids is! List || ids.length > maxClients) {
      throw const FormatException('Invalid approval audience.');
    }
    final selected = ids.map((id) => _identifier(id, _id)).toSet().toList()
      ..sort();
    final count = hasCounts
        ? json['audience_selection_count']
        : selected.length;
    final obsolete = hasCounts ? json['audience_obsolete_count'] : 0;
    if (count is! int ||
        obsolete is! int ||
        obsolete < 0 ||
        count != selected.length + obsolete ||
        count > maxClients ||
        (mode == FoodAlternativeAudienceMode.allClients
            ? count != 0
            : count == 0)) {
      throw const FormatException('Invalid approval audience selection.');
    }
    return FoodAlternativeAudience._(
      mode,
      List.unmodifiable(selected),
      hasCounts ? count : null,
      hasCounts ? obsolete : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'audience_mode': mode.apiName,
    'audience_client_ids': clientIds,
    'audience_selection_count': ?_selectionCount,
    'audience_obsolete_count': ?_obsoleteCount,
  };

  Map<String, dynamic> toRequestJson() {
    if (obsoleteCount != 0) {
      throw const FormatException(
        'Choose the current client selection before saving.',
      );
    }
    return {'audience_mode': mode.apiName, 'audience_client_ids': clientIds};
  }
}

enum FoodAlternativeApprovalAction {
  foodApprovalAdded(FoodAlternativeApprovalKind.foodApproval, true),
  foodApprovalRemoved(FoodAlternativeApprovalKind.foodApproval, false),
  foodApprovalUpdated(
    FoodAlternativeApprovalKind.foodApproval,
    false,
    updated: true,
  ),
  exchangeListApprovalAdded(
    FoodAlternativeApprovalKind.exchangeListApproval,
    true,
  ),
  exchangeListApprovalRemoved(
    FoodAlternativeApprovalKind.exchangeListApproval,
    false,
  ),
  exchangeListApprovalUpdated(
    FoodAlternativeApprovalKind.exchangeListApproval,
    false,
    updated: true,
  ),
  foodPairExclusionAdded(FoodAlternativeApprovalKind.foodPairExclusion, true),
  foodPairExclusionRemoved(
    FoodAlternativeApprovalKind.foodPairExclusion,
    false,
  ),
  clientExclusionAdded(FoodAlternativeApprovalKind.clientExclusion, true),
  clientExclusionRemoved(FoodAlternativeApprovalKind.clientExclusion, false);

  const FoodAlternativeApprovalAction(
    this.kind,
    this.added, {
    this.updated = false,
  });
  final FoodAlternativeApprovalKind kind;
  final bool added;
  final bool updated;

  String get apiName =>
      '${kind.apiName}_${updated
          ? 'updated'
          : added
          ? 'added'
          : 'removed'}';
}

class FoodAlternativeRelationship {
  const FoodAlternativeRelationship._({
    required this.kind,
    this.originalFoodId,
    this.alternativeFoodId,
    this.exchangeListId,
    this.clientId,
  });

  final FoodAlternativeApprovalKind kind;
  final String? originalFoodId;
  final String? alternativeFoodId;
  final String? exchangeListId;
  final String? clientId;

  factory FoodAlternativeRelationship.fromJson(Map<String, dynamic> json) {
    final kind = FoodAlternativeApprovalKind.values.firstWhere(
      (kind) => kind.apiName == json['kind'],
      orElse: () => throw const FormatException('Invalid approval kind.'),
    );
    final original = _optionalId(json, 'original_food_id', _foodId);
    final alternative = _optionalId(json, 'alternative_food_id', _foodId);
    final list = _optionalId(json, 'exchange_list_id', _id);
    final client = _optionalId(json, 'client_id', _id);
    final valid = switch (kind) {
      FoodAlternativeApprovalKind.foodApproval ||
      FoodAlternativeApprovalKind.foodPairExclusion =>
        original != null &&
            alternative != null &&
            list == null &&
            client == null,
      FoodAlternativeApprovalKind.exchangeListApproval =>
        original == null &&
            alternative == null &&
            list != null &&
            client == null,
      FoodAlternativeApprovalKind.clientExclusion =>
        client != null && alternative != null,
    };
    if (!valid || (original != null && original == alternative)) {
      throw const FormatException('Invalid approval relationship.');
    }
    return FoodAlternativeRelationship._(
      kind: kind,
      originalFoodId: original,
      alternativeFoodId: alternative,
      exchangeListId: list,
      clientId: client,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.apiName,
    'original_food_id': ?originalFoodId,
    'alternative_food_id': ?alternativeFoodId,
    'exchange_list_id': ?exchangeListId,
    'client_id': ?clientId,
  };
}

class FoodAlternativeApproval {
  const FoodAlternativeApproval._({
    required this.id,
    required this.relationship,
    required this.dietitianId,
    required this.status,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
    required this.createdBy,
    required this.updatedBy,
    this.referencesAvailable,
    this.exchangeListStatus,
    this.audience,
  });

  final String id;
  final FoodAlternativeRelationship relationship;
  final String dietitianId;
  final FoodAlternativeApprovalStatus status;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String createdBy;
  final String updatedBy;

  /// Reference availability from a management read, independent of stored status.
  final bool? referencesAvailable;
  final ApprovalExchangeListStatus? exchangeListStatus;
  final FoodAlternativeAudience? audience;

  FoodAlternativeAudienceMode? get audienceMode =>
      audience?.mode ??
      (relationship.kind.supportsAudience
          ? FoodAlternativeAudienceMode.allClients
          : null);

  factory FoodAlternativeApproval.fromJson(Map<String, dynamic> json) {
    final dietitianId = _identifier(json['dietitian_id'], _id);
    final createdAt = _time(json['created_at']);
    final updatedAt = _time(json['updated_at']);
    final createdBy = _identifier(json['created_by'], _id);
    final updatedBy = _identifier(json['updated_by'], _id);
    final referencesAvailable = json['references_available'];
    if (referencesAvailable != null && referencesAvailable is! bool) {
      throw const FormatException('Invalid approval reference availability.');
    }
    if (createdBy != dietitianId ||
        updatedBy != dietitianId ||
        updatedAt.isBefore(createdAt)) {
      throw const FormatException('Invalid approval attribution.');
    }
    final relationship = FoodAlternativeRelationship.fromJson(json);
    return FoodAlternativeApproval._(
      id: _identifier(json['id'], _approvalId),
      relationship: relationship,
      dietitianId: dietitianId,
      status: _status(json['status']),
      revision: _revision(json['revision']),
      createdAt: createdAt,
      updatedAt: updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy,
      referencesAvailable: referencesAvailable as bool?,
      audience: FoodAlternativeAudience._read(json, relationship.kind),
      exchangeListStatus: switch (json['exchange_list_status']) {
        null => null,
        'active' => ApprovalExchangeListStatus.active,
        'archived' => ApprovalExchangeListStatus.archived,
        'unavailable' => ApprovalExchangeListStatus.unavailable,
        _ => throw const FormatException(
          'Invalid approval exchange list status.',
        ),
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    ...relationship.toJson(),
    'dietitian_id': dietitianId,
    'status': status.name,
    'revision': revision,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'created_by': createdBy,
    'updated_by': updatedBy,
    'references_available': ?referencesAvailable,
    'exchange_list_status': ?exchangeListStatus?.name,
    ...?audience?.toJson(),
  };
}

class FoodAlternativeApprovalSnapshot {
  const FoodAlternativeApprovalSnapshot._({
    required this.status,
    required this.revision,
    required this.foodLabels,
    this.exchangeListName,
    this.exchangeListRevision,
    this.audience,
  });

  final FoodAlternativeApprovalStatus status;
  final int revision;
  final Map<String, String> foodLabels;
  final String? exchangeListName;
  final int? exchangeListRevision;
  final FoodAlternativeAudience? audience;

  factory FoodAlternativeApprovalSnapshot._fromJson(
    Object? value,
    FoodAlternativeRelationship relationship,
  ) {
    if (value is! Map<String, dynamic> ||
        value['food_labels'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid approval snapshot.');
    }
    final labels = <String, String>{
      for (final entry
          in (value['food_labels'] as Map<String, dynamic>).entries)
        _identifier(entry.key, _foodId): _label(entry.value, 120),
    };
    final pairIds = [
      ?relationship.originalFoodId,
      ?relationship.alternativeFoodId,
    ];
    final hasList = relationship.exchangeListId != null;
    if (!pairIds.every(labels.containsKey) ||
        (hasList
            ? labels.length < ExchangeList.minAlternatives ||
                  labels.length > ExchangeList.maxAlternatives + pairIds.length
            : labels.length != pairIds.length ||
                  value.containsKey('exchange_list_name') ||
                  value.containsKey('exchange_list_revision'))) {
      throw const FormatException('Invalid approval snapshot references.');
    }
    return FoodAlternativeApprovalSnapshot._(
      status: _status(value['status']),
      revision: _revision(value['revision']),
      foodLabels: Map.unmodifiable(labels),
      audience: FoodAlternativeAudience._read(value, relationship.kind),
      exchangeListName: hasList
          ? _label(value['exchange_list_name'], ExchangeList.maxNameLength)
          : null,
      exchangeListRevision: hasList
          ? _revision(value['exchange_list_revision'])
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'revision': revision,
    'food_labels': foodLabels,
    'exchange_list_name': ?exchangeListName,
    'exchange_list_revision': ?exchangeListRevision,
    ...?audience?.toJson(),
  };
}

class FoodAlternativeApprovalHistoryEntry {
  const FoodAlternativeApprovalHistoryEntry._({
    required this.id,
    required this.approvalId,
    required this.relationship,
    required this.action,
    required this.dietitianId,
    required this.actorId,
    required this.occurredAt,
    required this.before,
    required this.after,
    required this.reason,
  });

  final String id;
  final String approvalId;
  final FoodAlternativeRelationship relationship;
  final FoodAlternativeApprovalAction action;
  final String dietitianId;
  final String actorId;
  final DateTime occurredAt;
  final FoodAlternativeApprovalSnapshot? before;
  final FoodAlternativeApprovalSnapshot after;
  final String? reason;

  factory FoodAlternativeApprovalHistoryEntry.fromJson(
    Map<String, dynamic> json,
  ) {
    final relationship = FoodAlternativeRelationship.fromJson(json);
    final action = _action(json['action']);
    final before = json['before'] == null && json.containsKey('before')
        ? null
        : FoodAlternativeApprovalSnapshot._fromJson(
            json['before'],
            relationship,
          );
    final after = FoodAlternativeApprovalSnapshot._fromJson(
      json['after'],
      relationship,
    );
    final actorId = _identifier(json['actor_id'], _id);
    final dietitianId = _identifier(json['dietitian_id'], _id);
    final active = after.status == FoodAlternativeApprovalStatus.active;
    final validChange = action.updated
        ? before?.status == FoodAlternativeApprovalStatus.active &&
              active &&
              after.audience != null
        : action.added == active &&
              before?.status != after.status &&
              (before != null || active);
    if (actorId != dietitianId ||
        action.kind != relationship.kind ||
        !validChange ||
        after.revision != (before?.revision ?? 0) + 1) {
      throw const FormatException('Invalid approval history transition.');
    }
    return FoodAlternativeApprovalHistoryEntry._(
      id: _identifier(json['id'], _historyId),
      approvalId: _identifier(json['approval_id'], _approvalId),
      relationship: relationship,
      action: action,
      dietitianId: dietitianId,
      actorId: actorId,
      occurredAt: _time(json['occurred_at']),
      before: before,
      after: after,
      reason: _historyReason(json['reason']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'approval_id': approvalId,
    ...relationship.toJson(),
    'action': action.apiName,
    'dietitian_id': dietitianId,
    'actor_id': actorId,
    'occurred_at': occurredAt.toIso8601String(),
    'before': before?.toJson(),
    'after': after.toJson(),
    'reason': reason,
  };
}

enum FoodAlternativeClientHistoryEventType {
  created('created'),
  revoked('revoked'),
  reactivated('reactivated'),
  audienceChanged('audience_changed'),
  clientReselected('client_reselected'),
  exclusionAdded('exclusion_added'),
  exclusionRemoved('exclusion_removed');

  const FoodAlternativeClientHistoryEventType(this.apiName);
  final String apiName;
}

enum FoodAlternativeClientHistoryScope {
  clientSpecific('client_specific'),
  general('general');

  const FoodAlternativeClientHistoryScope(this.apiName);
  final String apiName;
}

enum FoodAlternativeHistoricalClientConfiguration {
  explicitlyIncluded('explicitly_included'),
  explicitlyExcluded('explicitly_excluded'),
  notExplicitlyConfigured('not_explicitly_configured');

  const FoodAlternativeHistoricalClientConfiguration(this.apiName);
  final String apiName;
}

class FoodAlternativeClientHistorySnapshot {
  const FoodAlternativeClientHistorySnapshot._(
    this.foodLabels,
    this.exchangeListName,
    this.audienceMode,
    this.clientConfiguration,
  );

  final Map<String, String> foodLabels;
  final String? exchangeListName;
  final FoodAlternativeAudienceMode? audienceMode;
  final FoodAlternativeHistoricalClientConfiguration? clientConfiguration;

  factory FoodAlternativeClientHistorySnapshot._fromJson(
    Object? value,
    FoodAlternativeRelationship relationship,
  ) {
    if (value is! Map<String, dynamic> ||
        value['food_labels'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid client history snapshot.');
    }
    final labels = <String, String>{
      for (final entry
          in (value['food_labels'] as Map<String, dynamic>).entries)
        _identifier(entry.key, _foodId): _label(entry.value, 120),
    };
    final pairIds = [
      ?relationship.originalFoodId,
      ?relationship.alternativeFoodId,
    ];
    final hasList = relationship.exchangeListId != null;
    if (!pairIds.every(labels.containsKey) ||
        labels.length > pairIds.length + (hasList ? 1 : 0) ||
        (!hasList && value.containsKey('exchange_list_name'))) {
      throw const FormatException('Invalid client history references.');
    }
    final mode = value['audience_mode'];
    final configuration = value['client_configuration'];
    if (!relationship.kind.supportsAudience &&
        (mode != null || configuration != null)) {
      throw const FormatException('Unexpected client audience configuration.');
    }
    return FoodAlternativeClientHistorySnapshot._(
      Map.unmodifiable(labels),
      hasList
          ? _label(value['exchange_list_name'], ExchangeList.maxNameLength)
          : null,
      relationship.kind.supportsAudience
          ? FoodAlternativeAudienceMode.values.firstWhere(
              (value) => value.apiName == mode,
              orElse: () => throw const FormatException(
                'Invalid historical audience mode.',
              ),
            )
          : null,
      relationship.kind.supportsAudience
          ? FoodAlternativeHistoricalClientConfiguration.values.firstWhere(
              (value) => value.apiName == configuration,
              orElse: () => throw const FormatException(
                'Invalid historical client configuration.',
              ),
            )
          : null,
    );
  }
}

class FoodAlternativeClientHistoryEntry {
  const FoodAlternativeClientHistoryEntry._({
    required this.id,
    required this.approvalId,
    required this.actorId,
    required this.relationship,
    required this.action,
    required this.eventType,
    required this.scope,
    required this.occurredAt,
    required this.before,
    required this.after,
    this.reason,
  });

  final String id;
  final String approvalId;
  final String actorId;
  final FoodAlternativeRelationship relationship;
  final FoodAlternativeApprovalAction action;
  final FoodAlternativeClientHistoryEventType eventType;
  final FoodAlternativeClientHistoryScope scope;
  final DateTime occurredAt;
  final FoodAlternativeClientHistorySnapshot? before;
  final FoodAlternativeClientHistorySnapshot after;
  final String? reason;

  factory FoodAlternativeClientHistoryEntry.fromJson(
    Map<String, dynamic> json,
  ) {
    final relationship = FoodAlternativeRelationship.fromJson(json);
    final action = _action(json['action']);
    final scope = FoodAlternativeClientHistoryScope.values.firstWhere(
      (value) => value.apiName == json['event_scope'],
      orElse: () =>
          throw const FormatException('Invalid client history scope.'),
    );
    final eventType = FoodAlternativeClientHistoryEventType.values.firstWhere(
      (value) => value.apiName == json['event_type'],
      orElse: () =>
          throw const FormatException('Invalid client history event type.'),
    );
    if (action.kind != relationship.kind ||
        (relationship.kind == FoodAlternativeApprovalKind.clientExclusion &&
            scope != FoodAlternativeClientHistoryScope.clientSpecific) ||
        (relationship.kind == FoodAlternativeApprovalKind.foodPairExclusion &&
            scope != FoodAlternativeClientHistoryScope.general)) {
      throw const FormatException('Invalid client history relationship.');
    }
    return FoodAlternativeClientHistoryEntry._(
      id: _identifier(json['id'], _historyId),
      approvalId: _identifier(json['approval_id'], _approvalId),
      actorId: _identifier(json['actor_id'], _id),
      relationship: relationship,
      action: action,
      eventType: eventType,
      scope: scope,
      occurredAt: _time(json['occurred_at']),
      before: json['before'] == null && json.containsKey('before')
          ? null
          : FoodAlternativeClientHistorySnapshot._fromJson(
              json['before'],
              relationship,
            ),
      after: FoodAlternativeClientHistorySnapshot._fromJson(
        json['after'],
        relationship,
      ),
      reason: _historyReason(json['reason']),
    );
  }
}

enum FoodAlternativeDecisionReason {
  assignmentUnavailable('assignment_unavailable'),
  foodUnavailable('food_unavailable'),
  clientExclusion('client_exclusion'),
  foodPairExclusion('food_pair_exclusion'),
  audienceRestricted('audience_restricted'),
  noApproval('no_approval');

  const FoodAlternativeDecisionReason(this.apiName);
  final String apiName;
}

class FoodAlternativeClientDecision {
  const FoodAlternativeClientDecision._({
    required this.alternativeFoodId,
    required this.approved,
    this.reason,
    this.individualApprovalId,
    this.exchangeListIds = const [],
  });

  final String alternativeFoodId;
  final bool approved;
  final FoodAlternativeDecisionReason? reason;
  final String? individualApprovalId;
  final List<String> exchangeListIds;

  factory FoodAlternativeClientDecision.fromJson(Map<String, dynamic> json) {
    final id = _identifier(json['alternative_food_id'], _foodId);
    if (json['approved'] == false) {
      return FoodAlternativeClientDecision._(
        alternativeFoodId: id,
        approved: false,
        reason: FoodAlternativeDecisionReason.values.firstWhere(
          (reason) => reason.apiName == json['reason'],
          orElse: () =>
              throw const FormatException('Invalid approval decision reason.'),
        ),
      );
    }
    final listIds = json['exchange_list_ids'];
    if (json['approved'] != true || listIds is! List) {
      throw const FormatException('Invalid approval decision.');
    }
    final individual = json['individual_approval_id'];
    if (individual == null && listIds.isEmpty) {
      throw const FormatException('Missing approval source.');
    }
    return FoodAlternativeClientDecision._(
      alternativeFoodId: id,
      approved: true,
      individualApprovalId: individual == null
          ? null
          : _identifier(individual, _approvalId),
      exchangeListIds: List.unmodifiable(
        listIds.map((id) => _identifier(id, _id)),
      ),
    );
  }
}

final _foodId = RegExp(r'^[a-z0-9-]{1,120}$');
final _id = RegExp(r'^(?!__.*__$)[A-Za-z0-9_-]{1,128}$');
final _approvalId = RegExp(r'^[a-f0-9]{64}$');
final _historyId = RegExp(r'^[A-Za-z0-9]{20}$');
final _reasonControls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

FoodAlternativeApprovalAction _action(Object? value) =>
    FoodAlternativeApprovalAction.values.firstWhere(
      (action) => action.apiName == value,
      orElse: () => throw const FormatException('Invalid approval action.'),
    );

String? _historyReason(Object? value) {
  if (value == null) return null;
  if (value is! String ||
      value.length > 500 ||
      value.isEmpty ||
      value != value.trim() ||
      _reasonControls.hasMatch(value)) {
    throw const FormatException('Invalid approval change reason.');
  }
  return value;
}

String _identifier(Object? value, RegExp pattern) {
  if (value is! String || !pattern.hasMatch(value)) {
    throw const FormatException('Invalid approval identifier.');
  }
  return value;
}

String? _optionalId(Map<String, dynamic> json, String key, RegExp pattern) =>
    json.containsKey(key) ? _identifier(json[key], pattern) : null;

String _label(Object? value, int limit) {
  if (value is! String || value.trim().isEmpty || value.length > limit) {
    throw const FormatException('Invalid historical label.');
  }
  return value;
}

FoodAlternativeApprovalStatus _status(Object? value) =>
    FoodAlternativeApprovalStatus.values.firstWhere(
      (status) => status.name == value,
      orElse: () => throw const FormatException('Invalid approval status.'),
    );

int _revision(Object? value) {
  if (value is! int || value < 1 || value > 9007199254740991) {
    throw const FormatException('Invalid approval revision.');
  }
  return value;
}

DateTime _time(Object? value) {
  final date = value is String ? DateTime.tryParse(value) : null;
  if (date == null ||
      date.year < 1 ||
      date.year > 9999 ||
      !date.isUtc ||
      date.toIso8601String() != value) {
    throw const FormatException('Invalid approval timestamp.');
  }
  return date;
}
