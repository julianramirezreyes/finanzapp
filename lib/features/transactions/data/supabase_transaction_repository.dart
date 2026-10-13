import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [TransactionRepository].
///
/// `authenticated` has no write privilege on `finanzapp_transactions`: every
/// write goes through `fz_create_transaction`, `fz_update_transaction`,
/// `fz_delete_transaction` or `fz_pay_credit_card`, and every list through
/// `fz_list_transactions` / `fz_list_household_transactions`. Identity comes
/// from the JWT on the server; the payloads never carry it as authority.
///
/// Server failures arrive as [DataFailure]s via `mapPostgrestError`
/// (`FZ423` -> `PeriodClosedFailure`, `FZ403` -> `ForbiddenFailure`, ...).
class SupabaseTransactionRepository implements TransactionRepository {
  SupabaseTransactionRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<List<Transaction>> getTransactions({
    DateTime? startDate,
    DateTime? endDate,
    String? budgetId,
    int limit = 50,
  }) => _call(() async {
    final result = await _client.rpc<dynamic>(
      'fz_list_transactions',
      params: {
        'p_start': ?startDate?.toUtc().toIso8601String(),
        'p_end': ?endDate?.toUtc().toIso8601String(),
        'p_budget_id': ?budgetId,
        'p_limit': limit,
      },
    );
    return _parseList(result);
  });

  @override
  Future<List<Transaction>> getHouseholdTransactions(String householdId) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_list_household_transactions',
          params: {'p_household_id': householdId},
        );
        return _parseList(result);
      });

  @override
  Future<void> createTransaction({
    required String accountId,
    required double amount,
    required String type,
    required String category,
    required String description,
    required DateTime date,
    required String context,
    String? householdId,
    String? budgetId,
    String? destinationAccountId,
    String? pocketId,
    bool excludeFromBalance = false,
    bool paidWithCreditCard = false,
    String? creditCardAccountId,
    String? vaultCardId,
    int installments = 1,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_transaction',
      params: {
        'p': {
          'account_id': accountId,
          'amount': amount,
          'type': type,
          'category': category,
          'description': description,
          'date': date.toUtc().toIso8601String(),
          'context': context,
          'exclude_from_balance': excludeFromBalance,
          'paid_with_credit_card': paidWithCreditCard,
          'household_id': ?householdId,
          'budget_id': ?budgetId,
          'destination_account_id': ?destinationAccountId,
          'pocket_id': ?pocketId,
          'credit_card_account_id': ?creditCardAccountId,
          'vault_card_id': ?vaultCardId,
          'installments': installments,
        },
      },
    );
  });

  @override
  Future<void> updateTransaction(Transaction transaction) => _call(() async {
    // The id travels as its own argument and the owner is the session user:
    // neither is trusted from the body.
    final payload = transaction.toJson()
      ..remove('id')
      ..remove('user_id');
    await _client.rpc<dynamic>(
      'fz_update_transaction',
      params: {'p_id': transaction.id, 'p': payload},
    );
  });

  @override
  Future<void> deleteTransaction(String id) => _call(() async {
    await _client.rpc<dynamic>('fz_delete_transaction', params: {'p_id': id});
  });

  @override
  Future<void> payCreditCard({
    required String vaultCardId,
    required double amount,
    required String accountId,
    required DateTime date,
    String? description,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_pay_credit_card',
      params: {
        'p': {
          'vault_card_id': vaultCardId,
          'amount': amount,
          'account_id': accountId,
          'date': date.toUtc().toIso8601String(),
          'description': description ?? 'Pago Tarjeta de Crédito',
        },
      },
    );
  });

  List<Transaction> _parseList(dynamic result) {
    if (result == null) return const [];
    return [
      for (final row in result as List)
        Transaction.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }
}
