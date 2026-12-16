import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/consultations/consultation.dart';
import '../../repo/authorization/authorization_repository.dart';

abstract class ConsultationRepository {
  Future<List<Consultation>> ownConsultations(String clientId);
  Future<Consultation> consultation(String consultationId);
  Future<List<Consultation>> dietitianConsultations();
  Future<List<Consultation>> clientConsultations(String clientId);
  Future<Consultation> scheduleConsultation({
    required String clientId,
    required Map<String, dynamic> body,
  });
  Future<Consultation> completeConsultation(String consultationId, {String? notes});
  Future<Consultation> updateConsultation(
    String consultationId,
    Map<String, dynamic> body,
  );
}

class DefaultConsultationRepository implements ConsultationRepository {
  DefaultConsultationRepository(this._authorizationRepository);

  final AuthorizationRepository _authorizationRepository;

  @override
  Future<List<Consultation>> ownConsultations(String clientId) async {
    final response = await _authorizationRepository.request('consultations/me');
    return Consultation.listFromJson(response['consultations']);
  }

  @override
  Future<Consultation> consultation(String consultationId) async {
    final response = await _authorizationRepository.request(
      'consultations/${Uri.encodeComponent(consultationId)}',
    );
    return Consultation.fromJson(response['consultation']);
  }

  @override
  Future<List<Consultation>> dietitianConsultations() async {
    final response = await _authorizationRepository.request(
      'dietitian/consultations',
    );
    return Consultation.listFromJson(response['consultations']);
  }

  @override
  Future<List<Consultation>> clientConsultations(String clientId) async {
    final response = await _authorizationRepository.request(
      'clients/${Uri.encodeComponent(clientId)}/consultations',
    );
    return Consultation.listFromJson(response['consultations']);
  }

  @override
  Future<Consultation> scheduleConsultation({
    required String clientId,
    required Map<String, dynamic> body,
  }) async {
    final response = await _authorizationRepository.request(
      'clients/${Uri.encodeComponent(clientId)}/consultations',
      method: 'POST',
      data: body,
    );
    return Consultation.fromJson(response['consultation']);
  }

  @override
  Future<Consultation> completeConsultation(String consultationId, {String? notes}) async {
    final response = await _authorizationRepository.request(
      'consultations/${Uri.encodeComponent(consultationId)}',
      method: 'PATCH',
      data: {'status': 'completed', if (notes != null && notes.isNotEmpty) 'notes': notes},
    );
    return Consultation.fromJson(response['consultation']);
  }

  @override
  Future<Consultation> updateConsultation(
    String consultationId,
    Map<String, dynamic> body,
  ) async {
    final response = await _authorizationRepository.request(
      'consultations/${Uri.encodeComponent(consultationId)}',
      method: 'PATCH',
      data: body,
    );
    return Consultation.fromJson(response['consultation']);
  }
}

final consultationRepositoryProvider = Provider<ConsultationRepository>(
  (ref) =>
      DefaultConsultationRepository(ref.read(authorizationRepositoryProvider)),
);
