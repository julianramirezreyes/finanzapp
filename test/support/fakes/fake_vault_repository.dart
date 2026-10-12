import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';

/// In-memory [VaultRepository] for UI tests: transport independent.
class FakeVaultRepository implements VaultRepository {
  FakeVaultRepository({
    this.onGetVaultItems,
    this.onGetVaultDebtSummary,
    this.deleteError,
  });

  /// Overrides [getVaultItems]; may throw to simulate a failing account.
  final Future<List<VaultItem>> Function(String accountId)? onGetVaultItems;

  /// Overrides [getVaultDebtSummary]; may throw.
  final Future<List<Map<String, dynamic>>> Function(String accountId)?
  onGetVaultDebtSummary;

  /// When set, [deleteVaultItem] throws it (e.g. `HasMovementsFailure`).
  final Object? deleteError;

  final List<({String accountId, String title, String data, bool isCard})>
  created = [];
  final List<({String accountId, String itemId, String title})> updated = [];
  final List<String> deleted = [];
  final List<String> settled = [];
  final List<String> archived = [];

  @override
  Future<List<VaultItem>> getVaultItems(String accountId) async =>
      onGetVaultItems == null ? const [] : onGetVaultItems!(accountId);

  @override
  Future<void> createVaultItem(
    String accountId,
    String title,
    String data,
    bool isCard,
  ) async {
    created.add((
      accountId: accountId,
      title: title,
      data: data,
      isCard: isCard,
    ));
  }

  @override
  Future<void> deleteVaultItem(String accountId, String itemId) async {
    final error = deleteError;
    if (error != null) throw error;
    deleted.add(itemId);
  }

  @override
  Future<double> settleCardDebt(String accountId, String itemId) async {
    settled.add(itemId);
    return 0;
  }

  @override
  Future<void> archiveCard(String accountId, String itemId) async {
    archived.add(itemId);
  }

  @override
  Future<void> updateVaultItem(
    String accountId,
    String itemId,
    String title,
    String data,
    bool isCard,
  ) async {
    updated.add((accountId: accountId, itemId: itemId, title: title));
  }

  @override
  Future<List<Map<String, dynamic>>> getVaultDebtSummary(
    String accountId,
  ) async => onGetVaultDebtSummary == null
      ? const []
      : onGetVaultDebtSummary!(accountId);
}
