import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [VaultRepository].
///
/// Reads are an RLS-filtered SELECT that also filters the account and the
/// session owner explicitly (RLS is the ceiling, not the filter). The client
/// has no write privilege on the vault table: every write goes through an
/// `fz_*` RPC, which identifies the caller from the JWT only.
///
/// Server failures arrive as `DataFailure`s via `mapPostgrestError`; in
/// particular `FZ412` (a card with movements) is a `HasMovementsFailure`, which
/// is what the vault screen turns into the settle-and-archive offer.
class SupabaseVaultRepository implements VaultRepository {
  SupabaseVaultRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'finanzapp_account_vault';

  /// `data` is a jsonb column: PostgREST would return it as an OBJECT, but
  /// [VaultItem] keeps it as a JSON string, so it is cast to text server side.
  /// The inner join on the account only carries the owner filter.
  static const _columns =
      'id,account_id,title,data:data::text,is_card,card_type,created_at,'
      'updated_at,finanzapp_accounts!inner(user_id)';

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<List<VaultItem>> getVaultItems(String accountId) => _call(() async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('account_id', accountId)
        .eq('finanzapp_accounts.user_id', requireSessionUserId(_client))
        .isFilter('deleted_at', null)
        .order('created_at', ascending: false);
    return rows.map(VaultItem.fromJson).toList();
  });

  @override
  Future<void> createVaultItem(
    String accountId,
    String title,
    String data,
    bool isCard,
  ) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_vault_item',
      params: {
        'p_account_id': accountId,
        'p_title': title,
        'p_data': data,
        'p_is_card': isCard,
      },
    );
  });

  @override
  Future<void> updateVaultItem(
    String accountId,
    String itemId,
    String title,
    String data,
    bool isCard,
  ) => _call(() async {
    // The item id alone identifies the row; the RPC never moves it between
    // accounts, so [accountId] is not sent.
    await _client.rpc<dynamic>(
      'fz_update_vault_item',
      params: {
        'p_item_id': itemId,
        'p_title': title,
        'p_data': data,
        'p_is_card': isCard,
      },
    );
  });

  @override
  Future<void> deleteVaultItem(String accountId, String itemId) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_delete_vault_item',
          params: {'p_item_id': itemId},
        );
      });

  /// The RPC answers a bare number (the amount forgiven); a second call finds
  /// no debt and answers 0.
  @override
  Future<double> settleCardDebt(String accountId, String itemId) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_settle_vault_card',
          params: {'p_item_id': itemId},
        );
        return switch (result) {
          final num amount => amount.toDouble(),
          final String text => double.tryParse(text) ?? 0.0,
          _ => 0.0,
        };
      });

  @override
  Future<void> archiveCard(String accountId, String itemId) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_archive_vault_item',
      params: {'p_item_id': itemId},
    );
  });

  @override
  Future<List<Map<String, dynamic>>> getVaultDebtSummary(String accountId) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_vault_debt_summary',
          params: {'p_account_id': accountId},
        );
        if (result == null) return const <Map<String, dynamic>>[];
        return [
          for (final row in result as List)
            Map<String, dynamic>.from(row as Map),
        ];
      });
}
