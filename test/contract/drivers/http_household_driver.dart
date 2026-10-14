import 'package:finanzapp_v2/features/household/data/http_household_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../household_contract.dart';

/// Drives [HttpHouseholdRepository] through a [FakeDioAdapter] transport.
class HttpHouseholdDriver implements HouseholdContractDriver {
  @override
  String get name => 'HttpHouseholdRepository';

  @override
  String? get skipReason => null;

  /// Go let either party accept, including the requester accepting their own
  /// request; the RPC answers FZ403 (accepted delta 1, 2026-10-13).
  @override
  String? get requesterAcceptSkip =>
      'Accepted delta: Go lets the requester accept their own request; '
      'Supabase allows only the invitee (FZ403).';

  HouseholdRepository _repo(FakeDioAdapter adapter) =>
      HttpHouseholdRepository(buildFakeDio(adapter));

  @override
  Future<HouseholdRepository> withHousehold(Household household) async => _repo(
    FakeDioAdapter(statusCode: 200, responseJson: householdWireJson(household)),
  );

  /// Go answers 404 when the user has no household.
  @override
  Future<HouseholdRepository> withoutHousehold() async =>
      _repo(FakeDioAdapter(statusCode: 404, responseText: 'not found'));

  @override
  Future<HouseholdRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  @override
  Future<HouseholdRepository> requesterAccepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  @override
  Future<HouseholdRepository> conflicting() async =>
      _repo(FakeDioAdapter(statusCode: 409, responseText: 'conflict'));

  @override
  Future<HouseholdRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
