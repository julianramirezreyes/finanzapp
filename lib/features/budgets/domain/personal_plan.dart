import 'package:finanzapp_v2/features/budgets/domain/budget.dart';

/// What remains of this member's household income after their share of the
/// household goals. Same split the personal banner already shows:
/// my income × (my income / both incomes), applied to every household quota.
double personalDisponible({
  required bool isUserA,
  required double incomeA,
  required double incomeB,
  required List<Budget> householdBudgets,
}) {
  final myIncome = isUserA ? incomeA : incomeB;
  final totalHouseholdIncome = incomeA + incomeB;
  final myRatio = totalHouseholdIncome > 0
      ? myIncome / totalHouseholdIncome
      : 0.5;

  double shareOf(String type) => householdBudgets
      .where((budget) => budget.type == type)
      .fold<double>(0, (sum, budget) => sum + budget.monthlyQuota);

  final myContribution =
      (shareOf('expense') + shareOf('saving') + shareOf('investment')) *
      myRatio;
  return myIncome - myContribution;
}

/// Base of the personal plan: household leftover plus named outside incomes.
double personalPlanTotal({
  required double disponible,
  required Iterable<double> extraIncomes,
}) {
  return disponible +
      extraIncomes.fold<double>(0, (sum, amount) => sum + amount);
}
