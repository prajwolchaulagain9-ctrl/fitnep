import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/data/api_client.dart';
import '../shared/data/api_client_provider.dart';

typedef FollowUpData = Map<String, dynamic>;

final followUpsProvider = FutureProvider.autoDispose
    .family<List<FollowUpData>, String>((ref, uid) async {
      final repo = ref.watch(followUpRepositoryProvider(uid));
      final data = await repo.load('follow-ups');
      return (data['tasks'] as List).cast<FollowUpData>();
    });

final followUpRepositoryProvider = Provider.autoDispose
    .family<FollowUpRepository, String>(
      (ref, uid) => FollowUpRepository(ref.watch(apiClientProvider).dio, uid),
    );

class FollowUpRepository {
  FollowUpRepository(this.dio, this.uid);
  final Dio dio;
  final String uid;
  Options get options => Options(extra: {ApiClient.expectedAccountUid: uid});
  Future<FollowUpData> load(String path) async {
    final result = await dio.get<FollowUpData>(path, options: options);
    return result.data!['data'] as FollowUpData;
  }

  Future<void> create(
    String client,
    String description,
    DateTime due,
    String target,
    bool chat,
  ) async {
    await dio.post<Object?>(
      'follow-ups/$client',
      options: options,
      data: {
        'description': description.trim(),
        'due_at': due.toUtc().toIso8601String(),
        'source': chat ? 'chat' : 'client',
        if (target == '@staff') 'queue': 'staff' else 'assignee_id': target,
      },
    );
  }

  Future<void> complete(String id) async {
    await dio.post<Object?>(
      'follow-ups/$id/complete',
      options: options,
      data: <String, dynamic>{},
    );
  }
}
