import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../model/notification_destination_remote_datasource.dart';
import '../model/notification_destination_repository_impl.dart';
import '../model/notification_destination_record.dart';
import '../model/notification_destination_repository.dart';
import '../model/get_notification_destination_usecase.dart';
import 'notification_controller.dart';

final notificationDestinationRemoteDatasourceProvider =
    Provider<NotificationDestinationRemoteDatasource>((ref) {
      return NotificationDestinationRemoteDatasourceImpl(
        ref.watch(apiClientProvider),
      );
    });

final notificationDestinationRepositoryProvider =
    Provider<NotificationDestinationRepository>((ref) {
      return NotificationDestinationRepositoryImpl(
        ref.watch(notificationDestinationRemoteDatasourceProvider),
      );
    });

final notificationDestinationProvider = FutureProvider.autoDispose
    .family<NotificationDestinationRecord, NotificationDestinationRequest>((
      ref,
      request,
    ) {
      return GetNotificationDestinationUseCase(
        ref.watch(notificationDestinationRepositoryProvider),
      )(request);
    });
