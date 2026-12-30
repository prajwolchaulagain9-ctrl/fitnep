import 'exchange_list.dart';

enum FoodAlternativeApprovalKind {
  foodApproval('food_approval'),
  exchangeListApproval('exchange_list_approval'),
  foodPairExclusion('food_pair_exclusion'),
  clientExclusion('client_exclusion');

  const FoodAlternativeApprovalKind(this.apiName);
  final String apiName;
}

enum FoodAlternativeApprovalStatus { active, revoked }

enum ApprovalExchangeListStatus { active, archived, unavailable }

enum FoodAlternativeApprovalAction {
  foodApprovalAdded(FoodAlternativeApprovalKind.foodApproval, true),
  foodApprovalRemoved(FoodAlternativeApprovalKind.foodApproval, false),
  exchangeListApprovalAdded(
    FoodAlternativeApprovalKind.exchangeListApproval,
    true,
  ),
  exchangeListApprovalRemoved(
    FoodAlternativeApprovalKind.exchangeListApproval,
    false,
  ),
  foodPairExclusionAdded(FoodAlternativeApprovalKind.foodPairExclusion, true),
  foodPairExclusionRemoved(
    FoodAlternativeApprovalKind.foodPairExclusion,
    false,
  ),
  clientExclusionAdded(FoodAlternativeApprovalKind.clientExclusion, true),
  clientExclusionRemoved(FoodAlternativeApprovalKind.clientExclusion, false);

  const FoodAlternativeApprovalAction(this.kind, this.added);
  final FoodAlternativeApprovalKind kind;
  final bool added;

  String get apiName => '${kind.apiName}_${added ? 'added' : 'removed'}';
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
    return FoodAlternativeApproval._(
      id: _identifier(json['id'], _approvalId),
      relationship: FoodAlternativeRelationship.fromJson(json),
      dietitianId: dietitianId,
      status: _status(json['status']),
      revision: _revision(json['revision']),
      createdAt: createdAt,
      updatedAt: updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy,
      referencesAvailable: referencesAvailable as bool?,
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
  };
}

class FoodAlternativeApprovalSnapshot {
  const FoodAlternativeApprovalSnapshot._({
    required this.status,
    required this.revision,
    required this.foodLabels,
    this.exchangeListName,
    this.exchangeListRevision,
  });

  final FoodAlternativeApprovalStatus status;
  final int revision;
  final Map<String, String> foodLabels;
  final String? exchangeListName;
  final int? exchangeListRevision;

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
    final action = FoodAlternativeApprovalAction.values.firstWhere(
      (action) => action.apiName == json['action'],
      orElse: () => throw const FormatException('Invalid approval action.'),
    );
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
    if (actorId != dietitianId ||
        action.kind != relationship.kind ||
        action.added !=
            (after.status == FoodAlternativeApprovalStatus.active) ||
        before?.status == after.status ||
        (before == null && !action.added) ||
        after.revision != (before?.revision ?? 0) + 1) {
      throw const FormatException('Invalid approval history transition.');
    }
    final reason = json['reason'];
    if (reason != null &&
        (reason is! String ||
            reason.length > 500 ||
            reason.isEmpty ||
            reason != reason.trim() ||
            _reasonControls.hasMatch(reason))) {
      throw const FormatException('Invalid approval change reason.');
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
      reason: reason as String?,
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

final _foodId = RegExp(r'^[a-z0-9-]{1,120}$');
final _id = RegExp(r'^(?!__.*__$)[A-Za-z0-9_-]{1,128}$');
final _approvalId = RegExp(r'^[a-f0-9]{64}$');
final _historyId = RegExp(r'^[A-Za-z0-9]{20}$');
final _reasonControls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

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
