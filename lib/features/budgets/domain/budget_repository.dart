import 'package:finanzapp_v2/features/budgets/domain/budget.dart';

/// Source-agnostic access to budgets and goals.
abstract interface class BudgetRepository {
  Future<List<Budget>> getBudgets({String? householdId});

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
  });

  Future<void> deleteBudget(String id);

  Future<void> updateBudget(Budget budget, {String? householdId});

  /// Throws `ConflictFailure` when any `expected_order` is stale; any other
  /// failure is a different `DataFailure`.
  Future<void> reorderBudgets(List<Budget> budgets, {String? householdId});
}
