import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';

/// In-memory [UserRepository] for UI tests: transport independent.
class FakeUserRepository implements UserRepository {
  FakeUserRepository({UserProfile? profile, this.error})
    : profile = profile ?? const UserProfile(id: 'user-1', email: 'u@test.dev');

  UserProfile profile;

  /// When set, every call throws it.
  final Object? error;

  final List<String> profileUpdates = [];

  /// How many times [ensureProvisioned] was called.
  int provisionCalls = 0;

  @override
  Future<UserProfile> getMe() async {
    if (error != null) throw error!;
    return profile;
  }

  @override
  Future<void> updateProfile({required String fullName}) async {
    if (error != null) throw error!;
    profileUpdates.add(fullName);
  }

  @override
  Future<void> ensureProvisioned() async {
    provisionCalls++;
    if (error != null) throw error!;
  }
}
