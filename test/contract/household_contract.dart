import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// The household JSON both backends send: the Go `GET /households/me` body and
/// the `fz_get_my_household()` result share key names and shapes.
Map<String, dynamic> householdWireJson(Household h) => {
  'id': h.id,
  'user_a_id': h.userAId,
  'user_b_id': h.userBId,
  'user_a_email': h.userAEmail,
  'user_b_email': h.userBEmail,
  'status': h.status,
  'created_at': h.createdAt.toUtc().toIso8601String(),
};

/// Builds a [HouseholdRepository] wired to a controllable backend double.
abstract class HouseholdContractDriver {
  String get name;

  String? get skipReason => null;

  /// Non-null when this implementation intentionally differs from Go for the
  /// requester accepting their own request (accepted delta 1, 2026-10-13).
  String? get requesterAcceptSkip => null;

  /// A repository whose backend answers [household] to `getMyHousehold`.
  Future<HouseholdRepository> withHousehold(Household household);

  /// A repository whose backend has no household for the user.
  Future<HouseholdRepository> withoutHousehold();

  /// A repository whose backend accepts every mutation.
  Future<HouseholdRepository> accepting();

  /// A repository whose backend refuses `acceptHousehold` because the caller
  /// is the requester, not the invitee.
  Future<HouseholdRepository> requesterAccepting();

  /// A repository whose backend refuses every mutation as a conflict (e.g.
  /// already in an active household).
  Future<HouseholdRepository> conflicting();

  /// A repository whose backend rejects every call with a server error.
  Future<HouseholdRepository> failing();
}

/// Behavior every [HouseholdRepository] implementation must satisfy.
void runHouseholdContract(HouseholdContractDriver driver) {
  group('${driver.name} satisfies the HouseholdRepository contract', () {
    final household = Household(
      id: 'h-1',
      userAId: 'user-a',
      userBId: 'user-b',
      userAEmail: 'a@test.dev',
      userBEmail: 'b@test.dev',
      status: 'active',
      createdAt: DateTime.utc(2026, 10, 14, 12),
    );

    test('maps every field of the user household', () async {
      final repo = await driver.withHousehold(household);

      final h = (await repo.getMyHousehold())!;

      expect(h.id, 'h-1');
      expect(h.userAId, 'user-a');
      expect(h.userBId, 'user-b');
      expect(h.userAEmail, 'a@test.dev');
      expect(h.userBEmail, 'b@test.dev');
      expect(h.status, 'active');
      expect(h.createdAt, DateTime.utc(2026, 10, 14, 12));
    });

    test(
      'a pending household with an empty slot keeps the slot null',
      () async {
        final repo = await driver.withHousehold(
          Household(
            id: 'h-2',
            userAId: 'user-a',
            userAEmail: 'a@test.dev',
            status: 'pending',
            createdAt: DateTime.utc(2026, 10, 14, 12),
          ),
        );

        final h = (await repo.getMyHousehold())!;

        expect(h.status, 'pending');
        expect(h.userBId, isNull);
        expect(h.userBEmail, isNull);
      },
    );

    test('no household is null, never a failure', () async {
      final repo = await driver.withoutHousehold();

      expect(await repo.getMyHousehold(), isNull);
    });

    test('request, accept, invite and remove complete', () async {
      final repo = await driver.accepting();

      await repo.requestHousehold('b@test.dev');
      await repo.acceptHousehold('h-1');
      await repo.inviteMember('h-1', 'c@test.dev');
      await repo.removeMember('h-1', 'user-b');
    });

    test('the requester cannot accept their own request', () async {
      final repo = await driver.requesterAccepting();

      expect(repo.acceptHousehold('h-1'), throwsException);
    }, skip: driver.requesterAcceptSkip);

    test('a conflict surfaces as an exception on every mutation', () async {
      final repo = await driver.conflicting();

      expect(repo.requestHousehold('b@test.dev'), throwsException);
      expect(repo.acceptHousehold('h-1'), throwsException);
      expect(repo.inviteMember('h-1', 'c@test.dev'), throwsException);
      expect(repo.removeMember('h-1', 'user-b'), throwsException);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getMyHousehold(), throwsException);
      expect(repo.requestHousehold('b@test.dev'), throwsException);
    });
  }, skip: driver.skipReason);
}
