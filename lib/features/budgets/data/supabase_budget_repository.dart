import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [BudgetRepository].
///
/// `authenticated` has no write privilege on `finanzapp_budgets` and cannot
/// read the computed `current_amount` from the table, so everything goes
/// through `fz_list_budgets`, `fz_create_budget`, `fz_update_budget`,
/// `fz_delete_budget` and `fz_reorder_budgets`. Identity comes from the JWT on
/// the server; payloads never carry it as authority.
///
/// Server failures arrive as `DataFailure`s via `mapPostgrestError`; a stale
/// `expected_order` (`FZ409`) is a `ConflictFailure`, exactly like the Http
/// path, so `executeBudgetReorder` keeps working unchanged.
class SupabaseBudgetRepository implements BudgetRepository {
  SupabaseBudgetRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<List<Budget>> getBudgets({String? householdId}) => _call(() async {
    final result = await _client.rpc<dynamic>(
      'fz_list_budgets',
      params: {'p_household_id': ?householdId},
    );
    if (result == null) return const <Budget>[];
    return [
      for (final row in result as List)
        Budget.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  });

  @override
  Future<void> createBudget({
    required String category,
    required double amount,
    required String period,
    String type = 'expense',
    double? targetAmount,
    DateTime? targetDate,
    String? icon,
    String? color,
    int months = 1,
    bool isRecurrent = false,
    String? householdId,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_budget',
      params: {
        'p': {
          'category': category,
          'amount': amount,
          'period': period,
          'type': type,
          'target_amount': targetAmount,
          'target_date': _plainDate(targetDate),
          'icon': icon,
          'color': color,
          'months': months,
          'is_recurrent': isRecurrent,
          'household_id': householdId,
        },
      },
    );
  });

  @override
  Future<void> deleteBudget(String id) => _call(() async {
    await _client.rpc<dynamic>('fz_delete_budget', params: {'p_id': id});
  });

  @override
  Future<void> updateBudget(Budget budget, {String? householdId}) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_update_budget',
          params: {
            'p_id': budget.id,
            'p': {
              'category': budget.category,
              'amount': budget.limitAmount,
              'period': budget.period,
              'type': budget.type,
              'target_amount': budget.targetAmount,
              'target_date': _plainDate(budget.targetDate),
              'icon': budget.icon,
              'color': budget.color,
              'months': budget.months,
              'is_recurrent': budget.isRecurrent,
              'household_id': householdId,
            },
          },
        );
      });

  @override
  Future<void> reorderBudgets(List<Budget> budgets, {String? householdId}) =>
      _call(() async {
        final items = [
          for (final entry in budgets.asMap().entries)
            {
              'id': entry.value.id,
              'order': entry.key,
              'expected_order': entry.value.displayOrder,
            },
        ];
        // Both arguments are required by the RPC: `null` scopes the batch to
        // the caller's personal budgets.
        await _client.rpc<dynamic>(
          'fz_reorder_budgets',
          params: {'p_household_id': householdId, 'p_items': items},
        );
      });

  /// `YYYY-MM-DD`, the only date shape the server accepts (same as Http).
  String? _plainDate(DateTime? date) => date?.toIso8601String().split('T')[0];
}
