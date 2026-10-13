import 'package:finanzapp_v2/features/budgets/data/http_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../budget_config_contract.dart';

/// Drives [HttpBudgetConfigRepository] through a [FakeDioAdapter] transport.
class HttpBudgetConfigDriver implements BudgetConfigContractDriver {
  @override
  String get name => 'HttpBudgetConfigRepository';

  @override
  String? get skipReason => null;

  BudgetConfigRepository _repo(FakeDioAdapter adapter) =>
      HttpBudgetConfigRepository(buildFakeDio(adapter));

  @override
  Future<BudgetConfigRepository> withConfig(BudgetConfig config) async => _repo(
    FakeDioAdapter(statusCode: 200, responseJson: configWireJson(config)),
  );

  /// The Go API answers 404 when no config exists yet.
  @override
  Future<BudgetConfigRepository> withoutConfig() async =>
      _repo(FakeDioAdapter(statusCode: 404, responseText: 'not found'));

  /// Go answered 500 "percentages must sum to 100".
  @override
  Future<BudgetConfigRepository> rejectingPercentages() async => _repo(
    FakeDioAdapter(
      statusCode: 500,
      responseText: 'percentages must sum to 100',
    ),
  );

  @override
  Future<BudgetConfigRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
