import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../vault_contract.dart';

/// Drives [SupabaseVaultRepository] through a [FakeSupabaseHttp] transport.
class SupabaseVaultDriver implements VaultContractDriver {
  @override
  String get name => 'SupabaseVaultRepository';

  @override
  String? get skipReason => null;

  Future<VaultRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseVaultRepository(fake.client);
  }

  @override
  Future<VaultRepository> withItems(List<VaultItem> items) =>
      _repo(FakeResponse.json(items.map(vaultItemWireJson).toList()));

  /// Writes answer with the row or null; the repository ignores the body.
  @override
  Future<VaultRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<VaultRepository> cardWithMovements() => _repo(
    FakeResponse.error(
      412,
      code: 'FZ412',
      message: 'No puedes eliminar una tarjeta con movimientos asociados',
    ),
  );

  /// `fz_settle_vault_card` answers a bare number.
  @override
  Future<VaultRepository> settling(double amount) =>
      _repo(FakeResponse.json(amount));

  @override
  Future<VaultRepository> alreadySettled() => _repo(FakeResponse.json(0));

  @override
  Future<VaultRepository> withDebt(List<Map<String, dynamic>> summary) =>
      _repo(FakeResponse.json(summary));

  @override
  Future<VaultRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
