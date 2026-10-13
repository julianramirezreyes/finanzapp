import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../budget_contract.dart';

/// Drives [SupabaseBudgetRepository] through a [FakeSupabaseHttp] transport.
class SupabaseBudgetDriver implements BudgetContractDriver {
  @override
  String get name => 'SupabaseBudgetRepository';

  @override
  String? get skipReason => null;

  Future<BudgetRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseBudgetRepository(fake.client);
  }

  @override
  Future<BudgetRepository> withBudgets(List<Budget> budgets) =>
      _repo(FakeResponse.json(budgets.map(budgetWireJson).toList()));

  /// Create and update answer with the row, delete and reorder with null; the
  /// repository ignores the body of every write.
  @override
  Future<BudgetRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<BudgetRepository> staleReorder() => _repo(
    FakeResponse.error(
      409,
      code: 'FZ409',
      message: 'El orden cambió, recarga e intenta de nuevo',
    ),
  );

  @override
  Future<BudgetRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
