import 'package:finanzapp_v2/features/household/domain/household.dart';

/// Source-agnostic access to the user's household and its members.
abstract interface class HouseholdRepository {
  /// Returns null when the user has no household ("not found" never leaks as a
  /// failure).
  Future<Household?> getMyHousehold();

  Future<void> requestHousehold(String email);

  Future<void> acceptHousehold(String householdId);

  Future<void> removeMember(String householdId, String memberId);

  Future<void> inviteMember(String householdId, String email);
}
