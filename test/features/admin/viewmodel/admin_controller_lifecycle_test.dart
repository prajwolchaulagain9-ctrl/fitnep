import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fitnep/model/admin/audit_log_entity.dart';
import 'package:fitnep/model/admin/client_entity.dart';
import 'package:fitnep/model/admin/staff_account_entity.dart';
import 'package:fitnep/repo/admin/admin_datasource.dart';

import '../../../support/admin_local_datasource.dart';

import 'package:fitnep/repo/admin/client_assignment_repository.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/viewmodel/admin/client_list_controller.dart';
import 'package:fitnep/viewmodel/admin/client_profile_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Riverpod keeps a notifier and calls `build()` again when its provider is
/// invalidated or a dependency changes. These tests guard the admin client
/// controllers against reassigning `late final` fields and against an older
/// load overwriting a newer one.
void main() {
  late List<ClientEntity> sample;

  setUpAll(() async {
    sample = await AdminLocalDatasource().getAllClients();
  });

  group('ClientListController', () {
    test("Given an invalidated admin controller, when it rebuilds, then it loads again", () async {
      final source = _ScriptedDatasource();
      final container = _container(source);
      addTearDown(container.dispose);

      expect(container.read(clientListControllerProvider).isLoading, isTrue);
      source.clientLists.single.complete([sample[0]]);
      await _settle();
      expect(container.read(clientListControllerProvider).allClients, [
        sample[0],
      ]);

      container.invalidate(clientListControllerProvider);
      // Before the fix this read threw a ProviderException wrapping a
      // LateInitializationError.
      final rebuilt = container.read(clientListControllerProvider);
      expect(rebuilt.isLoading, isTrue);
      expect(rebuilt.errorMessage, isNull);
      expect(source.clientLists, hasLength(2));

      source.clientLists.last.complete([sample[0], sample[1]]);
      await _settle();
      final state = container.read(clientListControllerProvider);
      expect(state.allClients, [sample[0], sample[1]]);
      expect(state.filteredClients, [sample[0], sample[1]]);
      expect(state.isLoading, isFalse);
    });

    test("Given an admin controller with a changed dependency, when it rebuilds, then it uses the new repository", () async {
      final first = _ScriptedDatasource();
      final second = _ScriptedDatasource();
      var current = first;
      final container = ProviderContainer(
        overrides: [adminDatasourceProvider.overrideWith((ref) => current)],
      );
      addTearDown(container.dispose);
      container.listen(clientListControllerProvider, (_, _) {});
      first.clientLists.single.complete([sample[0]]);
      await _settle();

      current = second;
      container.invalidate(adminDatasourceProvider);
      expect(container.read(clientListControllerProvider).errorMessage, isNull);
      expect(first.clientLists, hasLength(1));
      expect(second.clientLists, hasLength(1));
      second.clientLists.single.complete([sample[1]]);
      await _settle();
      expect(container.read(clientListControllerProvider).allClients, [
        sample[1],
      ]);
    });

    test("Given two overlapping loads, when the older load finishes last, then it cannot overwrite the newer one", () async {
      final source = _ScriptedDatasource();
      final container = _container(source);
      addTearDown(container.dispose);
      container.listen(clientListControllerProvider, (_, _) {});

      container.invalidate(clientListControllerProvider);
      container.read(clientListControllerProvider);
      expect(source.clientLists, hasLength(2));

      source.clientLists[1].complete([sample[1]]);
      await _settle();
      source.clientLists[0].complete([sample[0]]);
      await _settle();
      expect(container.read(clientListControllerProvider).allClients, [
        sample[1],
      ]);

      // An older failure is ignored too, including after refresh().
      final refresh = container
          .read(clientListControllerProvider.notifier)
          .refresh();
      container.invalidate(clientListControllerProvider);
      container.read(clientListControllerProvider);
      source.clientLists[3].complete([sample[2]]);
      await _settle();
      source.clientLists[2].completeError(Exception('stale'));
      await refresh;
      final state = container.read(clientListControllerProvider);
      expect(state.allClients, [sample[2]]);
      expect(state.errorMessage, isNull);
      expect(state.isLoading, isFalse);
    });
  });

  group('ClientProfileController', () {
    test(
      "Given a listened admin controller, when its dependencies change, then it rebuilds and keeps every dependency usable",
      () async {
        final first = _ScriptedDatasource();
        final second = _ScriptedDatasource();
        var current = first;
        final api = _AssignmentApi();
        final container = ProviderContainer(
          overrides: [
            adminDatasourceProvider.overrideWith((ref) => current),
            clientAssignmentRepositoryProvider.overrideWithValue(
              ClientAssignmentRepository(api.dio),
            ),
            routeSessionProvider.overrideWith(
              (ref) async => (
                uid: 'admin-1',
                role: FitNepRole.admin,
                auditRead: true,
                paymentsVerify: true,
                plansReview: false,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        final client = sample[0];
        final provider = clientProfileControllerProvider(client.id);
        final errors = <Object>[];
        container.listen(
          provider,
          (_, _) {},
          onError: (error, _) => errors.add(error),
        );
        container.listen(routeSessionProvider, (_, _) {});
        await container.read(routeSessionProvider.future);
        first.completeProfile(client);
        await _settle();
        expect(container.read(provider).client, client);

        // Invalidate while the page still listens.
        container.invalidate(provider);
        expect(container.read(provider).isLoading, isTrue);
        first.completeProfile(client);
        await _settle();
        expect(container.read(provider).client, client);

        // A dependency change rebuilds against the new repository.
        current = second;
        container.invalidate(adminDatasourceProvider);
        expect(container.read(provider).isLoading, isTrue);
        expect(second.clientsById, hasLength(1));
        expect(second.auditLogs, hasLength(1));
        second.completeProfile(client);
        await _settle();
        expect(container.read(provider).client, client);
        expect(errors, isEmpty);

        // The assignment repository set by the latest build is used.
        final notifier = container.read(provider.notifier);
        const dietitian = StaffAccount(
          uid: 'dietitian-2',
          name: 'Dietitian Two',
          email: 'dietitian2@fitnep.test',
          role: StaffRole.dietitian,
          isActive: true,
        );
        expect(await notifier.assignDietitian(dietitian), isTrue);
        expect(
          api.paths,
          contains(
            'admin/client-assignments/${Uri.encodeComponent(client.id)}',
          ),
        );
        expect(
          container.read(provider).client?.assignedDietitianId,
          'dietitian-2',
        );

        // The deactivation use case and lookups go to the new repository.
        final deactivation = notifier.deactivateClient('Requested by client');
        await _settle();
        expect(second.deactivations, ['${client.id}:Requested by client']);
        second.clientsById.last.complete(
          client.copyWith(status: ClientStatus.inactive),
        );
        await _settle();
        second.auditLogs.last.complete(const []);
        expect(await deactivation, isTrue);
        expect(container.read(provider).client?.status, ClientStatus.inactive);
        expect(first.deactivations, isEmpty);
        expect(errors, isEmpty);
      },
    );

    test("Given two overlapping loads in the newer controller, when the older load finishes last, then it cannot overwrite the newer one", () async {
      final source = _ScriptedDatasource();
      final container = _container(source);
      addTearDown(container.dispose);
      final client = sample[0];
      final provider = clientProfileControllerProvider(client.id);
      container.listen(provider, (_, _) {});

      container.invalidate(provider);
      container.read(provider);
      expect(source.clientsById, hasLength(2));

      final renamed = client.copyWith(name: 'Newest name');
      source.clientsById[1].complete(renamed);
      source.auditLogs[1].complete(const []);
      await _settle();
      source.clientsById[0].complete(client);
      source.auditLogs[0].complete(const []);
      await _settle();
      expect(container.read(provider).client?.name, 'Newest name');

      // A stale failure does not replace the newer result either.
      container.invalidate(provider);
      container.read(provider);
      container.invalidate(provider);
      container.read(provider);
      source.clientsById[3].complete(client);
      source.auditLogs[3].complete(const []);
      await _settle();
      source.clientsById[2].completeError(Exception('stale'));
      source.auditLogs[2].complete(const []);
      await _settle();
      final state = container.read(provider);
      expect(state.client, client);
      expect(state.errorMessage, isNull);
      expect(state.isLoading, isFalse);
    });

    test("Given an admin controller is disposed, when a load finishes later, then the load is ignored", () async {
      final source = _ScriptedDatasource();
      final container = _container(source);
      addTearDown(container.dispose);
      final client = sample[0];
      final provider = clientProfileControllerProvider(client.id);
      final subscription = container.listen(provider, (_, _) {});
      subscription.close();
      await _settle();
      source.completeProfile(client);
      await _settle();
      // Reading again starts a fresh controller and load.
      expect(container.read(provider).isLoading, isTrue);
      expect(source.clientsById, hasLength(2));
    });
  });
}

ProviderContainer _container(AdminDatasource source) => ProviderContainer(
  overrides: [
    adminDatasourceProvider.overrideWithValue(source),
    clientAssignmentRepositoryProvider.overrideWithValue(
      ClientAssignmentRepository(_AssignmentApi().dio),
    ),
  ],
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);

/// Each call returns a future the test completes, so the order in which
/// loads finish is under the test's control.
class _ScriptedDatasource extends AdminLocalDatasource {
  final clientLists = <Completer<List<ClientEntity>>>[];
  final clientsById = <Completer<ClientEntity>>[];
  final auditLogs = <Completer<List<AuditLogEntity>>>[];
  final deactivations = <String>[];

  void completeProfile(ClientEntity client) {
    clientsById.last.complete(client);
    auditLogs.last.complete(const []);
  }

  @override
  Future<List<ClientEntity>> getAllClients() {
    final completer = Completer<List<ClientEntity>>();
    clientLists.add(completer);
    return completer.future;
  }

  @override
  Future<ClientEntity> getClientById(String id) {
    final completer = Completer<ClientEntity>();
    clientsById.add(completer);
    return completer.future;
  }

  @override
  Future<List<AuditLogEntity>> getAuditLogsForClient(String id) {
    final completer = Completer<List<AuditLogEntity>>();
    auditLogs.add(completer);
    return completer.future;
  }

  @override
  Future<void> deactivateClient(
    String clientId,
    String reason,
    String adminId,
    String adminName,
  ) async {
    deactivations.add('$clientId:$reason');
  }
}

class _AssignmentApi {
  _AssignmentApi() {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          paths.add(request.path);
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: request,
              data: const {},
            ),
          );
        },
      ),
    );
  }

  final Dio dio = Dio(BaseOptions(baseUrl: 'https://fitnep.test/'));
  final paths = <String>[];
}
