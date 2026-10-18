import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/household/domain/household_repository.dart';

final householdRepositoryProvider = Provider<HouseholdRepository>((ref) {
  return SupabaseHouseholdRepository(ref.watch(supabaseClientProvider));
});
