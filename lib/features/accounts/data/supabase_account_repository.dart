import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_rows.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [AccountRepository].
///
/// Reads filter by the session user explicitly (RLS is the ceiling, not the
/// filter). Writes go through the `fz_*` RPCs, except the rename-style UPDATE
/// of the five columns granted to `authenticated`.
class SupabaseAccountRepository implements AccountRepository {
  SupabaseAccountRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'finanzapp_accounts';
  static const _columns =
      'id,name,type,balance,currency,include_in_net_worth,display_order,'
      'cutoff_day';

  @override
  Future<List<Account>> getAccounts() => _call(() async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('user_id', requireSessionUserId(_client))
        .isFilter('deleted_at', null)
        .order('display_order', ascending: true)
        .order('created_at', ascending: false);
    return rows.map(Account.fromJson).toList();
  });

  @override
  Future<void> createAccount(
    String name,
    String type,
    String currency,
    double initialBalance, {
    bool includeInNetWorth = true,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_account',
      params: {
        'p_name': name,
        'p_type': type,
        'p_currency': currency,
        'p_initial_balance': initialBalance,
        'p_include_in_net_worth': includeInNetWorth,
      },
    );
  });

  @override
  Future<void> updateAccount(Account account) => _call(() async {
    final rows = await _client
        .from(_table)
        .update({
          'name': account.name,
          'type': account.type,
          'currency': account.currency,
          'include_in_net_worth': account.includeInNetWorth,
          'cutoff_day': account.cutoffDay,
        })
        .eq('id', account.id)
        .eq('user_id', requireSessionUserId(_client))
        .select('id');
    // RLS hides rows that are not ours: an empty result means nothing changed.
    if (rows.isEmpty) {
      throw const NotFoundFailure('Cuenta no encontrada');
    }
  });

  @override
  Future<void> reorderAccounts(List<Account> accounts) => _call(() async {
    final items = [
      for (final (index, account) in accounts.indexed)
        {'id': account.id, 'order': index},
    ];
    await _client.rpc<dynamic>(
      'fz_reorder_accounts',
      params: {'p_items': items},
    );
  });

  @override
  Future<void> deleteAccount(String accountId) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_delete_account',
      params: {'p_account_id': accountId},
    );
  });

  @override
  Future<Map<String, dynamic>> getDebtSummary(String accountId) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_account_debt_summary',
          params: {'p_account_id': accountId},
        );
        return Map<String, dynamic>.from(result as Map);
      });

  @override
  Future<Map<String, dynamic>> getAccountWithPockets(String accountId) =>
      _call(() async {
        final userId = requireSessionUserId(_client);
        final accounts = await _client
            .from(_table)
            .select(_columns)
            .eq('id', accountId)
            .eq('user_id', userId)
            .isFilter('deleted_at', null);
        if (accounts.isEmpty) {
          throw const NotFoundFailure('Cuenta no encontrada');
        }
        final pocketRows = await _client
            .from(pocketsTable)
            .select(pocketColumns)
            .eq('account_id', accountId)
            .order('created_at', ascending: true);
        final pockets = pocketRows.map(normalizePocketRow).toList();
        final balance = (accounts.first['balance'] as num).toDouble();
        final pocketsTotal = pockets.fold<double>(
          0,
          (sum, p) => sum + (p['balance'] as num).toDouble(),
        );
        return {
          ...accounts.first,
          'pockets': pockets,
          'total_value': balance + pocketsTotal,
        };
      });

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);
}
