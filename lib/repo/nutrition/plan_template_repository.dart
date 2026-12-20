import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/app_constants.dart';
import '../../model/authorization/account.dart';
import '../../model/nutrition/plan_template.dart';
import '../authorization/authorization_repository.dart';

final planTemplateRepositoryProvider = Provider<PlanTemplateRepository>(
  (ref) => PlanTemplateRepository(ref.watch(authorizationRepositoryProvider)),
);

/// The diet plan template library shared by all dietitians. Ownership is
/// checked by the backend on every edit and delete.
class PlanTemplateRepository {
  const PlanTemplateRepository(this._api);

  final AuthorizationRepository _api;

  Future<PlanTemplateList> list({bool mineOnly = false}) async {
    final data = await _api.request(
      AppConstants.planTemplatesEndpoint,
      query: {'owner': mineOnly ? 'me' : 'all'},
    );
    try {
      return PlanTemplateList.fromJson(data);
    } on FormatException {
      throw const AuthorizationFailure('Could not read the template library.');
    }
  }

  Future<PlanTemplate> get(String id) =>
      _template(AppConstants.planTemplateEndpoint(id), method: 'GET');

  Future<PlanTemplate> create(
    PlanTemplateDraft draft, {
    required String requestId,
  }) => _template(
    AppConstants.planTemplatesEndpoint,
    method: 'POST',
    data: {...draft.toJson(), 'request_id': requestId},
  );

  Future<PlanTemplate> update(
    PlanTemplateSummary template,
    PlanTemplateDraft draft,
  ) => _template(
    AppConstants.planTemplateEndpoint(template.id),
    method: 'PATCH',
    data: {...draft.toJson(), 'revision': template.revision},
  );

  Future<PlanTemplate> duplicate(
    PlanTemplateSummary template, {
    required String requestId,
  }) => _template(
    '${AppConstants.planTemplateEndpoint(template.id)}/duplicate',
    method: 'POST',
    data: {'request_id': requestId},
  );

  Future<void> delete(PlanTemplateSummary template) => _api.request(
    '${AppConstants.planTemplateEndpoint(template.id)}/delete',
    method: 'POST',
    data: {'revision': template.revision},
  );

  Future<PlanTemplate> _template(
    String path, {
    required String method,
    Map<String, dynamic>? data,
  }) async {
    final result = await _api.request(path, method: method, data: data);
    try {
      final template = result['template'];
      if (template is! Map) throw const FormatException('Missing template.');
      return PlanTemplate.fromJson(Map<String, dynamic>.from(template));
    } on FormatException {
      throw const AuthorizationFailure('Could not read the template.');
    }
  }
}
