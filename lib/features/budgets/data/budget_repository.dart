import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/http_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';

final budgetRepositoryProvider = Provider<BudgetRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.budgets)) {
    DataSource.http => HttpBudgetRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseBudgetRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
