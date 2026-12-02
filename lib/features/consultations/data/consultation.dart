import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/nepal_time.dart';
import '../../authorization/data/authorization_repository.dart';

enum ConsultationMode {
  video('video', 'Video call'),
  phone('phone', 'Phone call'),
  inPerson('in_person', 'In person');

  const ConsultationMode(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static ConsultationMode fromApi(Object? value) =>
      values.firstWhere((mode) => mode.apiValue == value, orElse: () => video);
}

enum ConsultationStatus {
  scheduled('scheduled', 'Scheduled'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const ConsultationStatus(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static ConsultationStatus fromApi(Object? value) => values.firstWhere(
    (status) => status.apiValue == value,
    orElse: () => scheduled,
  );
}

class Consultation {
  const Consultation({
    required this.id,
    required this.clientId,
    required this.scheduledAt,
    required this.durationMinutes,
    required this.mode,
    required this.status,
    this.clientName,
    this.dietitianId,
    this.dietitianName,
    this.location,
    this.notes,
    this.completedAt,
  });

  factory Consultation.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Invalid consultation.');
    final id = json['id'];
    final clientId = json['client_id'];
    final scheduledAt = DateTime.tryParse(
      json['scheduled_at'] as String? ?? '',
    );
    if (id is! String ||
        clientId is! String ||
        scheduledAt == null ||
        json['duration_minutes'] is! int ||
        json['status'] is! String) {
      throw const FormatException('Invalid consultation.');
    }
    return Consultation(
      id: id,
      clientId: clientId,
      clientName: _optionalName(json['client_name']),
      dietitianId: json['dietitian_id'] as String?,
      dietitianName: _optionalName(json['dietitian_name']),
      scheduledAt: scheduledAt.toUtc(),
      durationMinutes: json['duration_minutes'] as int,
      mode: ConsultationMode.fromApi(json['mode']),
      location: json['location'] as String?,
      notes: json['notes'] as String?,
      status: ConsultationStatus.fromApi(json['status']),
      completedAt: _optionalDate(json['completed_at']),
    );
  }

  final String id;
  final String clientId;

  /// Shown on the dietitian agenda; the client payload does not include it.
  final String? clientName;
  final String? dietitianId;
  final String? dietitianName;

  /// The absolute instant of the consultation, always held in UTC.
  final DateTime scheduledAt;
  final int durationMinutes;
  final ConsultationMode mode;
  final String? location;
  final String? notes;
  final ConsultationStatus status;
  final DateTime? completedAt;

  bool get isScheduled => status == ConsultationStatus.scheduled;

  bool get isUpcoming => isScheduled && scheduledAt.isAfter(DateTime.now());

  /// Completion is only allowed once the appointment's start time has passed.
  bool get hasStarted => !scheduledAt.isAfter(DateTime.now());

  /// The appointment's Nepal wall-clock fields, for display.
  DateTime get nepalScheduledAt => nepalWallClock(scheduledAt);

  /// A video or phone consultation can expose its meeting link when the care
  /// team provided one as an http(s) URL.
  String? get meetingLink {
    if (mode == ConsultationMode.inPerson) return null;
    final value = location?.trim();
    if (value == null || value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    return uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.host.isNotEmpty
        ? value
        : null;
  }

  /// A human-readable place for in-person sessions, otherwise any free text.
  String? get place {
    final value = location?.trim();
    return value == null || value.isEmpty || value == meetingLink
        ? null
        : value;
  }

  static String? _optionalName(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static DateTime? _optionalDate(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  static List<Consultation> listFromJson(Object? json) {
    if (json is! List) throw const FormatException('Invalid consultations.');
    return json.map(Consultation.fromJson).toList(growable: false);
  }
}

/// The client's own consultations.
final ownConsultationsProvider = FutureProvider.autoDispose
    .family<List<Consultation>, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('consultations/me');
      return Consultation.listFromJson(response['consultations']);
    }, retry: (_, _) => null);

/// One consultation, reached from a consultation notification. The backend
/// scopes it to the owning client, the assigned dietitian or an admin.
final consultationProvider = FutureProvider.autoDispose
    .family<Consultation, String>((ref, consultationId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('consultations/${Uri.encodeComponent(consultationId)}');
      return Consultation.fromJson(response['consultation']);
    }, retry: (_, _) => null);

/// Every consultation for the clients currently assigned to the acting
/// dietitian. The backend enforces the assignment scope.
final dietitianConsultationsProvider =
    FutureProvider.autoDispose<List<Consultation>>((ref) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('dietitian/consultations');
      return Consultation.listFromJson(response['consultations']);
    }, retry: (_, _) => null);

/// The consultations of an assigned client, for the care team.
final clientConsultationsProvider = FutureProvider.autoDispose
    .family<List<Consultation>, String>((ref, clientId) async {
      final response = await ref
          .watch(authorizationRepositoryProvider)
          .request('clients/${Uri.encodeComponent(clientId)}/consultations');
      return Consultation.listFromJson(response['consultations']);
    }, retry: (_, _) => null);

Future<Consultation> scheduleConsultation(
  WidgetRef ref,
  String clientId,
  Map<String, dynamic> body,
) async {
  final response = await ref
      .read(authorizationRepositoryProvider)
      .request(
        'clients/${Uri.encodeComponent(clientId)}/consultations',
        method: 'POST',
        data: body,
      );
  return Consultation.fromJson(response['consultation']);
}

/// Only the assigned dietitian may complete a consultation; the backend
/// validates the status and the current assignment.
Future<Consultation> completeConsultation(
  WidgetRef ref,
  String consultationId,
) async {
  final response = await ref
      .read(authorizationRepositoryProvider)
      .request(
        'consultations/${Uri.encodeComponent(consultationId)}',
        method: 'PATCH',
        data: {'status': 'completed'},
      );
  return Consultation.fromJson(response['consultation']);
}

Future<Consultation> updateConsultation(
  WidgetRef ref,
  String consultationId,
  Map<String, dynamic> body,
) async {
  final response = await ref
      .read(authorizationRepositoryProvider)
      .request(
        'consultations/${Uri.encodeComponent(consultationId)}',
        method: 'PATCH',
        data: body,
      );
  return Consultation.fromJson(response['consultation']);
}
