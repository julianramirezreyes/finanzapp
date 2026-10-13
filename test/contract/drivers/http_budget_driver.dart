import 'package:finanzapp_v2/features/budgets/data/http_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../budget_contract.dart';

/// Drives [HttpBudgetRepository] through a [FakeDioAdapter] transport.
class HttpBudgetDriver implements BudgetContractDriver {
  @override
  String get name => 'HttpBudgetRepository';

  @override
  String? get skipReason => null;

  BudgetRepository _repo(FakeDioAdapter adapter) =>
      HttpBudgetRepository(buildFakeDio(adapter));

  @override
  Future<BudgetRepository> withBudgets(List<Budget> budgets) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: budgets.map(budgetWireJson).toList(),
    ),
  );

  @override
  Future<BudgetRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  /// The Go API answers 409 with a plain-text body for a stale reorder.
  @override
  Future<BudgetRepository> staleReorder() async => _repo(
    FakeDioAdapter(
      statusCode: 409,
      responseText: 'budget reorder: stale state',
    ),
  );

  @override
  Future<BudgetRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
