import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/household_repository.dart';
import 'package:finanzapp_v2/features/household/data/household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/periods/data/period_repository.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_household_repository.dart';
import '../../support/fakes/fake_household_snapshot_repository.dart';
import '../../support/fakes/fake_period_repository.dart';

void main() {
  test('the providers yield the three Supabase implementations', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);

    expect(
      container.read(householdRepositoryProvider),
      isA<SupabaseHouseholdRepository>(),
    );
    expect(
      container.read(householdSnapshotRepositoryProvider),
      isA<SupabaseHouseholdSnapshotRepository>(),
    );
    expect(
      container.read(periodRepositoryProvider),
      isA<SupabasePeriodRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final HouseholdRepository household = FakeHouseholdRepository();
    final HouseholdSnapshotRepository snapshot =
        FakeHouseholdSnapshotRepository();
    final PeriodRepository period = FakePeriodRepository();
    expect(await household.getMyHousehold(), isNull);
    expect(await snapshot.getSnapshot('h', 2026, 1), isEmpty);
    expect(await period.getPeriods('h'), isEmpty);
  });
}
