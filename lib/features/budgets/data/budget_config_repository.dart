import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/http_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';

final budgetConfigRepositoryProvider = Provider<BudgetConfigRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.budgets)) {
    DataSource.http => HttpBudgetConfigRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseBudgetConfigRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
