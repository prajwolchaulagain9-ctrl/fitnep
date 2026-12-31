import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audit_log_entity.dart';
import 'client_list_controller.dart';

final auditLogControllerProvider =
    FutureProvider.autoDispose<List<AuditLogEntity>>(
      (ref) => ref.watch(adminRepositoryProvider).getAllAuditLogs(),
      retry: (retryCount, error) => null,
    );
