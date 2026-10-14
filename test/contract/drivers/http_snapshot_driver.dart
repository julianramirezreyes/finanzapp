import 'package:finanzapp_v2/features/household/data/http_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../snapshot_contract.dart';

/// Drives [HttpHouseholdSnapshotRepository] through a [FakeDioAdapter]
/// transport.
class HttpSnapshotDriver implements SnapshotContractDriver {
  @override
  String get name => 'HttpHouseholdSnapshotRepository';

  @override
  String? get skipReason => null;

  HouseholdSnapshotRepository _repo(FakeDioAdapter adapter) =>
      HttpHouseholdSnapshotRepository(buildFakeDio(adapter));

  @override
  Future<HouseholdSnapshotRepository> withSnapshot(
    SnapshotScenario scenario,
  ) async => _repo(
    FakeDioAdapter(statusCode: 200, responseJson: snapshotWireJson(scenario)),
  );

  /// Go answers 404 when the month has no snapshot.
  @override
  Future<HouseholdSnapshotRepository> withoutSnapshot() async =>
      _repo(FakeDioAdapter(statusCode: 404, responseText: 'not found'));

  @override
  Future<HouseholdSnapshotRepository> accepting(String syncedId) async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {'id': syncedId}));

  /// Go answers 409 for a mutation on a settled period.
  @override
  Future<HouseholdSnapshotRepository> settledPeriod() async => _repo(
    FakeDioAdapter(
      statusCode: 409,
      responseJson: {'error': 'El periodo está liquidado'},
    ),
  );

  @override
  Future<HouseholdSnapshotRepository> forbidding() async =>
      _repo(FakeDioAdapter(statusCode: 403, responseText: 'forbidden'));

  @override
  Future<HouseholdSnapshotRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
