import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_personal_income_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';

final personalIncomeRepositoryProvider = Provider<PersonalIncomeRepository>((
  ref,
) {
  return SupabasePersonalIncomeRepository(ref.watch(supabaseClientProvider));
});

final personalIncomesProvider = FutureProvider<List<PersonalIncome>>((
  ref,
) async {
  return ref.watch(personalIncomeRepositoryProvider).list();
});
