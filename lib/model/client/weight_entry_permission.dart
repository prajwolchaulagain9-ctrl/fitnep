import 'package:cloud_firestore/cloud_firestore.dart';

/// Permission granted by a client for a staff member to enter their weight.
///
/// Stored under `clients/{clientId}/weight_entry_permissions/{permissionId}`.
/// A permission is active when `isActive` is true and `revokedAt` is null.
class WeightEntryPermission {
  const WeightEntryPermission({
    required this.id,
    required this.clientId,
    required this.staffId,
    required this.grantedAt,
    this.expiresAt,
    required this.isActive,
    this.revokedAt,
  });

  /// Builds a permission from a Firestore document snapshot.
  factory WeightEntryPermission.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    if (data == null) {
      throw const FormatException(
        'Weight entry permission document has no data.',
      );
    }
    return _fromMap(data, id: snapshot.id);
  }

  /// Builds a permission from a JSON map.
  factory WeightEntryPermission.fromJson(Map<String, dynamic> json) {
    return _fromMap(json, id: json['id'] as String?);
  }

  static WeightEntryPermission _fromMap(
    Map<String, dynamic> json, {
    required String? id,
  }) {
    return WeightEntryPermission(
      id: id ?? json['id'] as String? ?? '',
      clientId: json['client_id'] as String? ?? '',
      staffId: json['staff_id'] as String? ?? '',
      grantedAt: _parseInstant(json['granted_at']),
      expiresAt: _parseInstantIfPresent(json['expires_at']),
      isActive: json['is_active'] as bool? ?? false,
      revokedAt: _parseInstantIfPresent(json['revoked_at']),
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
      'granted_at': grantedAt,
      if (expiresAt != null) 'expires_at': expiresAt,
      'is_active': isActive,
      if (revokedAt != null) 'revoked_at': revokedAt,
    };
  }

  /// JSON representation (id is included for round-tripping).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'client_id': clientId,
      'staff_id': staffId,
      'granted_at': grantedAt.toIso8601String(),
      if (expiresAt != null) 'expires_at': expiresAt!.toIso8601String(),
      'is_active': isActive,
      if (revokedAt != null) 'revoked_at': revokedAt!.toIso8601String(),
    };
  }

  /// Creates a copy with the given fields replaced.
  WeightEntryPermission copyWith({
    String? id,
    String? clientId,
    String? staffId,
    DateTime? grantedAt,
    DateTime? expiresAt,
    bool? isActive,
    DateTime? revokedAt,
    bool clearExpiresAt = false,
    bool clearRevokedAt = false,
  }) {
    return WeightEntryPermission(
      id: id ?? this.id,
      clientId: clientId ?? this.clientId,
      staffId: staffId ?? this.staffId,
      grantedAt: grantedAt ?? this.grantedAt,
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
      isActive: isActive ?? this.isActive,
      revokedAt: clearRevokedAt ? null : (revokedAt ?? this.revokedAt),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WeightEntryPermission &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          clientId == other.clientId &&
          staffId == other.staffId &&
          grantedAt == other.grantedAt &&
          expiresAt == other.expiresAt &&
          isActive == other.isActive &&
          revokedAt == other.revokedAt;

  @override
  int get hashCode => Object.hash(
        id,
        clientId,
        staffId,
        grantedAt,
        expiresAt,
        isActive,
        revokedAt,
      );

  /// Unique permission identifier.
  final String id;

  /// The client who granted permission.
  final String clientId;

  /// The staff member who was granted permission.
  final String staffId;

  /// When the client granted permission.
  final DateTime grantedAt;

  /// Optional expiry for the permission.
  final DateTime? expiresAt;

  /// Whether the permission is currently active.
  final bool isActive;

  /// When the permission was revoked, if ever.
  final DateTime? revokedAt;

  /// Whether this permission is currently valid (active, not expired, not revoked).
  bool get isValid {
    if (!isActive) return false;
    if (revokedAt != null) return false;
    if (expiresAt != null && DateTime.now().toUtc().isAfter(expiresAt!)) {
      return false;
    }
    return true;
  }
}
