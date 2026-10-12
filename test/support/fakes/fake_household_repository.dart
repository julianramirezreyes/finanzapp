import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';

/// In-memory [HouseholdRepository] for UI tests: transport independent.
class FakeHouseholdRepository implements HouseholdRepository {
  FakeHouseholdRepository({this.household});

  final Household? household;
  final List<String> requested = [];
  final List<String> accepted = [];
  final List<({String householdId, String memberId})> removed = [];
  final List<({String householdId, String email})> invited = [];

  @override
  Future<Household?> getMyHousehold() async => household;

  @override
  Future<void> requestHousehold(String email) async {
    requested.add(email);
  }

  @override
  Future<void> acceptHousehold(String householdId) async {
    accepted.add(householdId);
  }

  @override
  Future<void> removeMember(String householdId, String memberId) async {
    removed.add((householdId: householdId, memberId: memberId));
  }

  @override
  Future<void> inviteMember(String householdId, String email) async {
    invited.add((householdId: householdId, email: email));
  }
}
