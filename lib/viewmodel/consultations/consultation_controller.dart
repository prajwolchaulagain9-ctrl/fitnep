import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/consultations/consultation.dart';
import '../../repo/consultations/consultation_repository.dart';

/// The client's own consultations.
final ownConsultationsProvider = FutureProvider.autoDispose
    .family<List<Consultation>, String>((ref, clientId) async {
      return ref
          .read(consultationRepositoryProvider)
          .ownConsultations(clientId);
    }, retry: (_, _) => null);

/// One consultation, reached from a consultation notification. The backend
/// scopes it to the owning client, the assigned dietitian or an admin.
final consultationProvider = FutureProvider.autoDispose
    .family<Consultation, String>((ref, consultationId) async {
      final consultation = await ref
          .read(consultationRepositoryProvider)
          .consultation(consultationId);
      return consultation;
    }, retry: (_, _) => null);

/// Every consultation for the clients currently assigned to the acting
/// dietitian. The backend enforces the assignment scope.
final dietitianConsultationsProvider =
    FutureProvider.autoDispose<List<Consultation>>((ref) async {
      return ref.read(consultationRepositoryProvider).dietitianConsultations();
    }, retry: (_, _) => null);

/// The consultations of an assigned client, for the care team.
final clientConsultationsProvider = FutureProvider.autoDispose
    .family<List<Consultation>, String>((ref, clientId) async {
      return ref
          .read(consultationRepositoryProvider)
          .clientConsultations(clientId);
    }, retry: (_, _) => null);

Future<Consultation> scheduleConsultation(
  WidgetRef ref,
  String clientId,
  Map<String, dynamic> body,
) async {
  final consultation = await ref
      .read(consultationRepositoryProvider)
      .scheduleConsultation(clientId: clientId, body: body);
  return consultation;
}

/// Only the assigned dietitian may complete a consultation; the backend
/// validates the status and the current assignment.
Future<Consultation> completeConsultation(
  WidgetRef ref,
  String consultationId, {
  String? notes,
}) async {
  final consultation = await ref
      .read(consultationRepositoryProvider)
      .completeConsultation(consultationId, notes: notes);
  return consultation;
}

Future<Consultation> updateConsultation(
  WidgetRef ref,
  String consultationId,
  Map<String, dynamic> body,
) async {
  final consultation = await ref
      .read(consultationRepositoryProvider)
      .updateConsultation(consultationId, body);
  return consultation;
}
