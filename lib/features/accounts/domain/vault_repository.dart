import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';

/// Source-agnostic access to an account's vault (cards and secure items).
abstract interface class VaultRepository {
  Future<List<VaultItem>> getVaultItems(String accountId);

  Future<void> createVaultItem(
    String accountId,
    String title,
    String data,
    bool isCard,
  );

  /// Throws `HasMovementsFailure` when the card has movements and cannot be
  /// hard-deleted without losing history.
  Future<void> deleteVaultItem(String accountId, String itemId);

  /// Drives the card's derived debt to zero without moving cash. Returns the
  /// settled amount.
  Future<double> settleCardDebt(String accountId, String itemId);

  /// Archives (soft-deletes) the card so it disappears from the vault and the
  /// debt rollups, without destroying its transaction history.
  Future<void> archiveCard(String accountId, String itemId);

  Future<void> updateVaultItem(
    String accountId,
    String itemId,
    String title,
    String data,
    bool isCard,
  );

  Future<List<Map<String, dynamic>>> getVaultDebtSummary(String accountId);
}
