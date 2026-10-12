import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';

/// In-memory [BudgetRepository] for UI tests: transport independent.
///
/// Tests extend it and override only the call they script or record.
class FakeBudgetRepository implements BudgetRepository {
  FakeBudgetRepository({List<Budget> budgets = const []})
    : budgets = List<Budget>.of(budgets);

  final List<Budget> budgets;

  /// Arguments of every [createBudget] call, keyed by parameter name.
  final List<Map<String, Object?>> created = [];

  @override
  Future<List<Budget>> getBudgets({String? householdId}) async =>
      List<Budget>.of(budgets);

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
  }) async {
    created.add({
      'category': category,
      'amount': amount,
      'period': period,
      'type': type,
      'targetAmount': targetAmount,
      'targetDate': targetDate,
      'icon': icon,
      'color': color,
      'months': months,
      'isRecurrent': isRecurrent,
      'householdId': householdId,
    });
  }

  @override
  Future<void> deleteBudget(String id) async {}

  @override
  Future<void> updateBudget(Budget budget, {String? householdId}) async {}

  @override
  Future<void> reorderBudgets(
    List<Budget> budgets, {
    String? householdId,
  }) async {}
}
