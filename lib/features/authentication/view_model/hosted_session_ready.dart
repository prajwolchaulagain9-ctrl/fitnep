import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../model/hosted_session_service.dart';

final hostedSessionReadyProvider = FutureProvider.autoDispose
    .family<String?, String>(
      (ref, uid) => ref.watch(hostedSessionServiceProvider).ensureFor(uid),
      retry: (count, error) => null,
    );
