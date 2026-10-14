import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/http_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';

final householdSnapshotRepositoryProvider =
    Provider<HouseholdSnapshotRepository>((ref) {
      return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.household)) {
        DataSource.http => HttpHouseholdSnapshotRepository(
          ref.watch(dioProvider),
        ),
        DataSource.supabase => SupabaseHouseholdSnapshotRepository(
          ref.watch(supabaseClientProvider),
        ),
      };
    });
