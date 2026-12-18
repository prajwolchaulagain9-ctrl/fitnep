import 'package:cloud_firestore/cloud_firestore.dart';

/// Status of a staff-requested client weight update.
enum WeightUpdateRequestStatus {
  /// The client has not yet responded to the request.
  pending,

  /// The client has recorded a weight in response to the request.
  completed,

  /// The request was cancelled by staff before the client responded.
  cancelled,
}

extension WeightUpdateRequestStatusExtension on WeightUpdateRequestStatus {
  String get value => switch (this) {
        WeightUpdateRequestStatus.pending => 'pending',
        WeightUpdateRequestStatus.completed => 'completed',
        WeightUpdateRequestStatus.cancelled => 'cancelled',
      };

  static WeightUpdateRequestStatus fromValue(String value) => switch (value) {
        'pending' => WeightUpdateRequestStatus.pending,
        'completed' => WeightUpdateRequestStatus.completed,
        'cancelled' => WeightUpdateRequestStatus.cancelled,
        _ => throw FormatException(
          'Invalid weight update request status: $value',
        ),
      };

  String get label => switch (this) {
        WeightUpdateRequestStatus.pending => 'Pending',
        WeightUpdateRequestStatus.completed => 'Completed',
        WeightUpdateRequestStatus.cancelled => 'Cancelled',
      };
}

/// A request from staff for a client to record their weight.
///
/// One document per request, stored under
/// `clients/{clientId}/weight_update_requests/{requestId}`.
class WeightUpdateRequest {
  const WeightUpdateRequest({
    required this.id,
    required this.clientId,
    required this.staffId,
    required this.requestDate,
    required this.status,
    this.message,
    required this.createdAt,
    this.updatedAt,
  });

  /// Builds a request from a Firestore document snapshot.
  factory WeightUpdateRequest.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    if (data == null) {
      throw const FormatException(
        'Weight update request document has no data.',
      );
    }
    return _fromMap(data, id: snapshot.id);
  }

  /// Builds a request from a JSON map.
  factory WeightUpdateRequest.fromJson(Map<String, dynamic> json) {
    return _fromMap(json, id: json['id'] as String?);
  }

  static WeightUpdateRequest _fromMap(
    Map<String, dynamic> json, {
    required String? id,
  }) {
    return WeightUpdateRequest(
      id: id ?? json['id'] as String? ?? '',
      clientId: json['client_id'] as String? ?? '',
      staffId: json['staff_id'] as String? ?? '',
      requestDate: _parseInstant(json['request_date']),
      status: WeightUpdateRequestStatusExtension.fromValue(
        json['status'] as String? ?? 'pending',
      ),
      message: json['message'] as String?,
      createdAt: _parseInstant(json['created_at']),
      updatedAt: _parseInstantIfPresent(json['updated_at']),
    );
  }

  static DateTime _parseInstant(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    throw const FormatException('Invalid timestamp.');
  }

  static DateTime? _parseInstantIfPresent(Object? value) {
    if (value == null) return null;
    return _parseInstant(value);
  }

  /// Firestore document representation.
  Map<String, dynamic> toFirestore() {
    return {
      'client_id': clientId,
      'staff_id': staffId,
      'request_date': requestDate,
      'status': status.value,
      if (message != null) 'message': message,
      'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
    };
  }

  /// JSON representation (id is included for round-tripping).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'client_id': clientId,
      'staff_id': staffId,
      'request_date': requestDate.toIso8601String(),
      'status': status.value,
      if (message != null) 'message': message,
      'created_at': createdAt.toIso8601String(),
      if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
    };
  }

  /// Creates a copy with the given fields replaced.
  WeightUpdateRequest copyWith({
    String? id,
    String? clientId,
    String? staffId,
    DateTime? requestDate,
    WeightUpdateRequestStatus? status,
    String? message,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool clearMessage = false,
    bool clearUpdatedAt = false,
  }) {
    return WeightUpdateRequest(
      id: id ?? this.id,
      clientId: clientId ?? this.clientId,
      staffId: staffId ?? this.staffId,
      requestDate: requestDate ?? this.requestDate,
      status: status ?? this.status,
      message: clearMessage ? null : (message ?? this.message),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: clearUpdatedAt ? null : (updatedAt ?? this.updatedAt),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WeightUpdateRequest &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          clientId == other.clientId &&
          staffId == other.staffId &&
          requestDate == other.requestDate &&
          status == other.status &&
          message == other.message &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
        id,
        clientId,
        staffId,
        requestDate,
        status,
        message,
        createdAt,
        updatedAt,
      );

  /// Unique request identifier.
  final String id;

  /// The client the request is for.
  final String clientId;

  /// The staff member who created the request.
  final String staffId;

  /// The date the request was made (Nepal calendar date, yyyy-MM-dd).
  final DateTime requestDate;

  /// Current status of the request.
  final WeightUpdateRequestStatus status;

  /// Optional message from staff to the client.
  final String? message;

  /// When the request was created.
  final DateTime createdAt;

  /// When the request was last updated (status change).
  final DateTime? updatedAt;
}
