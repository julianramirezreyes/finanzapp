import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../snapshot_contract.dart';

/// Drives [SupabaseHouseholdSnapshotRepository] through a [FakeSupabaseHttp]
/// transport.
class SupabaseSnapshotDriver implements SnapshotContractDriver {
  @override
  String get name => 'SupabaseHouseholdSnapshotRepository';

  @override
  String? get skipReason => null;

  Future<HouseholdSnapshotRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseHouseholdSnapshotRepository(fake.client);
  }

  @override
  Future<HouseholdSnapshotRepository> withSnapshot(SnapshotScenario scenario) =>
      _repo(FakeResponse.json(snapshotWireJson(scenario)));

  @override
  Future<HouseholdSnapshotRepository> withoutSnapshot() => _repo(
    FakeResponse.error(
      404,
      code: 'FZ404',
      message: 'Este mes no tiene historial',
    ),
  );

  /// Sync answers the id as a JSON string; the void RPCs ignore the body.
  @override
  Future<HouseholdSnapshotRepository> accepting(String syncedId) =>
      _repo(FakeResponse.json(syncedId));

  @override
  Future<HouseholdSnapshotRepository> settledPeriod() => _repo(
    FakeResponse.error(
      423,
      code: 'FZ423',
      message: 'El periodo está liquidado y no admite cambios',
    ),
  );

  @override
  Future<HouseholdSnapshotRepository> forbidding() => _repo(
    FakeResponse.error(
      403,
      code: 'FZ403',
      message: 'No tienes acceso a este hogar',
    ),
  );

  @override
  Future<HouseholdSnapshotRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
