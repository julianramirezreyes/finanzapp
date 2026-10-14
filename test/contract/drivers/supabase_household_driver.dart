import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../household_contract.dart';

/// Drives [SupabaseHouseholdRepository] through a [FakeSupabaseHttp]
/// transport.
class SupabaseHouseholdDriver implements HouseholdContractDriver {
  @override
  String get name => 'SupabaseHouseholdRepository';

  @override
  String? get skipReason => null;

  @override
  String? get requesterAcceptSkip => null;

  Future<HouseholdRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseHouseholdRepository(fake.client);
  }

  @override
  Future<HouseholdRepository> withHousehold(Household household) =>
      _repo(FakeResponse.json(householdWireJson(household)));

  /// `fz_get_my_household()` answers SQL null when there is no household.
  @override
  Future<HouseholdRepository> withoutHousehold() =>
      _repo(FakeResponse.json(null));

  /// The mutations ignore the body (request returns the new household JSON,
  /// the others void).
  @override
  Future<HouseholdRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<HouseholdRepository> requesterAccepting() => _repo(
    FakeResponse.error(
      403,
      code: 'FZ403',
      message: 'Solo la persona invitada puede aceptar',
    ),
  );

  @override
  Future<HouseholdRepository> conflicting() => _repo(
    FakeResponse.error(
      409,
      code: 'FZ409',
      message: 'Ya perteneces a un hogar activo',
    ),
  );

  @override
  Future<HouseholdRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
