import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';

/// In-memory [BudgetConfigRepository] for UI tests: transport independent.
class FakeBudgetConfigRepository implements BudgetConfigRepository {
  FakeBudgetConfigRepository({this.config});

  /// Returned by [getConfig]; an empty (new) config when null.
  final BudgetConfig? config;
  final List<BudgetConfig> upserts = [];

  @override
  Future<BudgetConfig> getConfig(String type, {String? householdId}) async =>
      config ??
      BudgetConfig(id: '', updatedAt: DateTime.now(), householdId: householdId);

  @override
  Future<BudgetConfig> upsertConfig(BudgetConfig config) async {
    upserts.add(config);
    return config;
  }
}
