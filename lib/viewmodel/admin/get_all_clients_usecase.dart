import '../../model/admin/client_entity.dart';
import '../../repo/admin/admin_repository.dart';

class GetAllClientsUseCase {
  final AdminRepository _repository;
  GetAllClientsUseCase(this._repository);

  Future<List<ClientEntity>> call() => _repository.getAllClients();
}
