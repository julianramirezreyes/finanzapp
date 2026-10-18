import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';

final householdSnapshotRepositoryProvider =
    Provider<HouseholdSnapshotRepository>((ref) {
      return SupabaseHouseholdSnapshotRepository(
        ref.watch(supabaseClientProvider),
      );
    });
