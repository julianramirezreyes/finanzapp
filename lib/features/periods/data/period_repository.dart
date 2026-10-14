import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/periods/data/http_period_repository.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/periods/domain/period_repository.dart';

final periodRepositoryProvider = Provider<PeriodRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.household)) {
    DataSource.http => HttpPeriodRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabasePeriodRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
