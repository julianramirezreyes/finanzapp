import 'dart:convert';

import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movements_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase implementation of [BankMovementsRepository].
///
/// Reads are RLS-filtered SELECTs (column SELECT grants exist for
/// `authenticated`; RLS is the ceiling, not the filter). The existing list RPC
/// `fz_list_transactions` caps results at 500 rows and cannot return transfers
/// RECEIVED by an account (it filters `account_id` only), so the bank history
/// reads the table directly with explicit filters and pages through results.
class SupabaseBankMovementsRepository implements BankMovementsRepository {
  SupabaseBankMovementsRepository(this._client);

  final SupabaseClient _client;

  static const _txTable = 'finanzapp_transactions';
  static const _vaultTable = 'finanzapp_account_vault';
  static const _pageSize = 500;

  static const _txColumns =
      'id,account_id,amount,type,category,description,date,context,'
      'household_id,budget_id,destination_account_id,pocket_id,'
      'exclude_from_balance,paid_with_credit_card,credit_card_account_id,'
      'vault_card_id,installments,created_at';

  static const _cardColumns =
      'id,account_id,title,is_card,data:data::text,deleted_at,'
      'finanzapp_accounts!inner(user_id)';

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  Future<List<Transaction>> _paged(
    PostgrestFilterBuilder<PostgrestList> Function() query,
  ) async {
    final result = <Transaction>[];
    var from = 0;
    while (true) {
      final rows = await query()
          .order('date', ascending: false)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(from, from + _pageSize - 1);
      for (final row in rows) {
        result.add(Transaction.fromJson(Map<String, dynamic>.from(row)));
      }
      if (rows.length < _pageSize) break;
      from += _pageSize;
    }
    return result;
  }

  @override
  Future<List<Transaction>> getBankTransactions(String bankId) => _call(() {
    return _paged(
      () => _client
          .from(_txTable)
          .select(_txColumns)
          .or('account_id.eq.$bankId,destination_account_id.eq.$bankId'),
    );
  });

  @override
  Future<List<Transaction>> getCardTransactions(List<String> cardIds) async {
    if (cardIds.isEmpty) return const [];
    return _call(() {
      return _paged(
        () => _client
            .from(_txTable)
            .select(_txColumns)
            .inFilter('vault_card_id', cardIds),
      );
    });
  }

  BankCardRef _card(Map<String, dynamic> row) {
    var isCredit = false;
    final data = row['data'];
    if (data is String && data.isNotEmpty) {
      try {
        final parsed = jsonDecode(data);
        isCredit = parsed is Map && parsed['card_type'] == 'credit';
      } catch (_) {
        isCredit = false;
      }
    }
    return BankCardRef(
      id: row['id'] as String,
      accountId: row['account_id'] as String,
      title: (row['title'] as String?) ?? '',
      isCredit: isCredit,
      archived: row['deleted_at'] != null,
    );
  }

  Future<List<BankCardRef>> _cards(String? bankId) => _call(() async {
    var q = _client
        .from(_vaultTable)
        .select(_cardColumns)
        .eq('is_card', true)
        .eq('finanzapp_accounts.user_id', requireSessionUserId(_client));
    if (bankId != null) q = q.eq('account_id', bankId);
    final rows = await q;
    return [for (final row in rows) _card(Map<String, dynamic>.from(row))];
  });

  @override
  Future<List<BankCardRef>> getBankCards(String bankId) => _cards(bankId);

  @override
  Future<List<BankCardRef>> getAllCards() => _cards(null);
}
