import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';

/// Source-agnostic access to the signed-in user's profile.
abstract interface class UserRepository {
  Future<UserProfile> getMe();

  Future<void> updateProfile({required String fullName});

  /// Makes sure the signed-in user has a profile row. Idempotent; called once
  /// per sign-in. The Go API provisions users on every request, so its
  /// implementation has nothing to do.
  Future<void> ensureProvisioned();
}
