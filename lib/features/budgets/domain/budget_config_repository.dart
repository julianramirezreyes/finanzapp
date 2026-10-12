import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';

/// Source-agnostic access to the budget waterfall configuration.
abstract interface class BudgetConfigRepository {
  /// Returns an empty config (blank id) when none exists yet; "not found"
  /// never leaks as a failure.
  Future<BudgetConfig> getConfig(String type, {String? householdId});

  Future<BudgetConfig> upsertConfig(BudgetConfig config);
}
