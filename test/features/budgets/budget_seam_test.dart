import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_budget_config_repository.dart';
import '../../support/fakes/fake_budget_repository.dart';

void main() {
  test('the providers yield the Supabase budget implementations', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    expect(
      container.read(budgetRepositoryProvider),
      isA<SupabaseBudgetRepository>(),
    );
    expect(
      container.read(budgetConfigRepositoryProvider),
      isA<SupabaseBudgetConfigRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final BudgetRepository budget = FakeBudgetRepository();
    final BudgetConfigRepository config = FakeBudgetConfigRepository();
    expect(await budget.getBudgets(), isEmpty);
    expect((await config.getConfig('personal')).id, '');
  });
}
