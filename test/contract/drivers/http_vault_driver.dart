import 'package:finanzapp_v2/features/accounts/data/http_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../vault_contract.dart';

/// Drives [HttpVaultRepository] through a [FakeDioAdapter] transport.
class HttpVaultDriver implements VaultContractDriver {
  @override
  String get name => 'HttpVaultRepository';

  @override
  String? get skipReason => null;

  VaultRepository _repo(FakeDioAdapter adapter) =>
      HttpVaultRepository(buildFakeDio(adapter));

  @override
  Future<VaultRepository> withItems(List<VaultItem> items) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: items.map(vaultItemWireJson).toList(),
    ),
  );

  @override
  Future<VaultRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  /// The Go API answers 409 with a plain-text body.
  @override
  Future<VaultRepository> cardWithMovements() async => _repo(
    FakeDioAdapter(
      statusCode: 409,
      responseText:
          'No puedes eliminar una tarjeta con movimientos asociados\n',
    ),
  );

  @override
  Future<VaultRepository> settling(double amount) async => _repo(
    FakeDioAdapter(statusCode: 200, responseJson: {'settled_amount': amount}),
  );

  @override
  Future<VaultRepository> alreadySettled() => settling(0);

  @override
  Future<VaultRepository> withDebt(List<Map<String, dynamic>> summary) async =>
      _repo(FakeDioAdapter(statusCode: 200, responseList: summary));

  @override
  Future<VaultRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
