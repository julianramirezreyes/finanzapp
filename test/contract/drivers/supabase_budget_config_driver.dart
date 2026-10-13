import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../budget_config_contract.dart';

/// Drives [SupabaseBudgetConfigRepository] through a [FakeSupabaseHttp]
/// transport.
class SupabaseBudgetConfigDriver implements BudgetConfigContractDriver {
  @override
  String get name => 'SupabaseBudgetConfigRepository';

  @override
  String? get skipReason => null;

  Future<BudgetConfigRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseBudgetConfigRepository(fake.client);
  }

  @override
  Future<BudgetConfigRepository> withConfig(BudgetConfig config) =>
      _repo(FakeResponse.json(configWireJson(config)));

  /// `fz_get_budget_config` returns SQL NULL when no config exists.
  @override
  Future<BudgetConfigRepository> withoutConfig() =>
      _repo(FakeResponse.json(null));

  @override
  Future<BudgetConfigRepository> rejectingPercentages() => _repo(
    FakeResponse.error(
      400,
      code: 'FZ400',
      message: 'Los porcentajes deben sumar 100',
    ),
  );

  @override
  Future<BudgetConfigRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
