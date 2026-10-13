import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_rows.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [PocketRepository].
///
/// Balance moves go through `fz_*` RPCs (atomic with the account balance);
/// the rename is a direct UPDATE of `name`, the only column granted. The RPCs
/// take only the pocket id: the account is derived and authorized server-side,
/// so the `accountId` parameter of the interface is used for read filters only.
class SupabasePocketRepository implements PocketRepository {
  SupabasePocketRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Pocket>> getPockets(String accountId) => _call(() async {
    // Pockets carry no owner column: the explicit owner filter goes through
    // the parent account (inner join), RLS stays the ceiling.
    final rows = await _client
        .from(pocketsTable)
        .select('$pocketColumns,finanzapp_accounts!inner(user_id)')
        .eq('account_id', accountId)
        .eq('finanzapp_accounts.user_id', requireSessionUserId(_client))
        .order('name', ascending: true);
    return rows.map((row) => Pocket.fromJson(normalizePocketRow(row))).toList();
  });

  @override
  Future<Pocket> createPocket(
    String accountId,
    String name,
    double initialBalance,
  ) => _rpcPocket('fz_create_pocket', {
    'p_account_id': accountId,
    'p_name': name,
    'p_initial_balance': initialBalance,
  });

  @override
  Future<Pocket> deposit(String accountId, String pocketId, double amount) =>
      _rpcPocket('fz_pocket_deposit', {
        'p_pocket_id': pocketId,
        'p_amount': amount,
      });

  @override
  Future<Pocket> withdraw(String accountId, String pocketId, double amount) =>
      _rpcPocket('fz_pocket_withdraw', {
        'p_pocket_id': pocketId,
        'p_amount': amount,
      });

  @override
  Future<void> deletePocket(String accountId, String pocketId) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_delete_pocket',
          params: {'p_pocket_id': pocketId},
        );
      });

  @override
  Future<Pocket> updatePocket(
    String accountId,
    String pocketId,
    String name,
  ) => _call(() async {
    final rows = await _client
        .from(pocketsTable)
        .update({'name': name})
        .eq('id', pocketId)
        .eq('account_id', accountId)
        .select(pocketColumns);
    // RLS hides pockets that are not ours: an empty result means nothing changed.
    if (rows.isEmpty) {
      throw const NotFoundFailure('Bolsillo no encontrado');
    }
    return Pocket.fromJson(normalizePocketRow(rows.first));
  });

  Future<Pocket> _rpcPocket(String fn, Map<String, dynamic> params) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(fn, params: params);
        return Pocket.fromJson(
          normalizePocketRow(Map<String, dynamic>.from(result as Map)),
        );
      });

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);
}
