import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';

final budgetConfigRepositoryProvider = Provider<BudgetConfigRepository>((ref) {
  return SupabaseBudgetConfigRepository(ref.watch(supabaseClientProvider));
});
