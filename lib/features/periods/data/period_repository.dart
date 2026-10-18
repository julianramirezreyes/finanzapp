import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/periods/domain/period_repository.dart';

final periodRepositoryProvider = Provider<PeriodRepository>((ref) {
  return SupabasePeriodRepository(ref.watch(supabaseClientProvider));
});
