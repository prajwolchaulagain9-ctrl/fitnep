import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/account.dart';
import '../../shared/data/authorization_repository.dart';

typedef ClientProfileFields = ({
  String fullName,
  String birthDate,
  String contactEmail,
  String phone,
  String gender,
});

class ClientProfile {
  const ClientProfile({
    required this.account,
    required this.fields,
    required this.guardianConfirmed,
  });

  final FitNepAccount account;
  final ClientProfileFields fields;
  final bool guardianConfirmed;
}

final clientProfileRepositoryProvider = Provider<ClientProfileRepository>(
  (ref) => ClientProfileRepository(ref.watch(authorizationRepositoryProvider)),
);

class ClientProfileRepository {
  const ClientProfileRepository(this._authorization);

  final AuthorizationRepository _authorization;

  Future<ClientProfile> load(String clientId) async =>
      _parse(clientId, await _authorization.request('profile/me'));

  Future<ClientProfile> save(
    String clientId,
    ClientProfileFields fields, {
    required bool guardianConfirmed,
    required bool updateGender,
  }) async => _parse(
    clientId,
    await _authorization.request(
      'profile/me',
      method: 'PATCH',
      data: {
        'expected_client_id': clientId,
        'full_name': fields.fullName,
        if (fields.birthDate.isNotEmpty) 'date_of_birth': fields.birthDate,
        'contact_email': fields.contactEmail.isEmpty
            ? null
            : fields.contactEmail,
        'contact_phone': fields.phone.isEmpty ? null : fields.phone,
        if (updateGender)
          'gender': fields.gender.isEmpty ? null : fields.gender,
        'guardian_consent_confirmed': guardianConfirmed,
      },
    ),
  );

  ClientProfile _parse(String clientId, Map<String, dynamic> response) {
    final value = response['account'];
    if (value is! Map || value['id'] != clientId) {
      throw const AuthorizationFailure(
        'Your session ended. Please sign in again.',
      );
    }
    final data = Map<String, dynamic>.from(value);
    final account = FitNepAccount.fromJson(data);
    return ClientProfile(
      account: account,
      fields: (
        fullName: account.fullName,
        birthDate: data['date_of_birth'] as String? ?? '',
        contactEmail: data['contact_email'] as String? ?? '',
        phone: data['contact_phone'] as String? ?? '',
        gender: data['gender'] as String? ?? '',
      ),
      guardianConfirmed: data['guardian_consent_confirmed'] == true,
    );
  }
}
