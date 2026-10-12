import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [UserRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class UserContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend holds [profile] for the signed-in user.
  Future<UserRepository> withProfile(UserProfile profile);

  /// A repository whose backend has no profile for the signed-in user.
  Future<UserRepository> withoutProfile();

  /// A repository whose backend rejects every call with a server error.
  Future<UserRepository> failing();
}

/// Behavior every [UserRepository] implementation must satisfy.
void runUserContract(UserContractDriver driver) {
  group('${driver.name} satisfies the UserRepository contract', () {
    test('getMe returns the stored profile', () async {
      final repo = await driver.withProfile(
        const UserProfile(
          id: 'u-1',
          email: 'ana@test.dev',
          fullName: 'Ana Gomez',
        ),
      );

      final profile = await repo.getMe();

      expect(profile.id, 'u-1');
      expect(profile.email, 'ana@test.dev');
      expect(profile.fullName, 'Ana Gomez');
    });

    test('getMe returns whichever profile the backend holds', () async {
      final repo = await driver.withProfile(
        const UserProfile(id: 'u-2', email: 'beto@test.dev', fullName: ''),
      );

      final profile = await repo.getMe();

      expect(profile.id, 'u-2');
      expect(profile.email, 'beto@test.dev');
      expect(profile.fullName, isEmpty);
    });

    test('getMe fails when the user has no profile', () async {
      final repo = await driver.withoutProfile();

      await expectLater(repo.getMe(), throwsException);
    });

    test('updateProfile completes for a valid name', () async {
      final repo = await driver.withProfile(
        const UserProfile(id: 'u-1', email: 'ana@test.dev', fullName: 'Ana'),
      );

      await repo.updateProfile(fullName: 'Ana Maria');
    });

    test('ensureProvisioned completes for a signed-in user', () async {
      final repo = await driver.withProfile(
        const UserProfile(id: 'u-1', email: 'ana@test.dev'),
      );

      await repo.ensureProvisioned();
    });

    test('getMe surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      await expectLater(repo.getMe(), throwsException);
    });

    test('updateProfile surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      await expectLater(repo.updateProfile(fullName: 'x'), throwsException);
    });
  }, skip: driver.skipReason);
}
