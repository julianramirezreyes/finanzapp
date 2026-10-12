import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';

/// Source-agnostic access to the signed-in user's profile.
abstract interface class UserRepository {
  Future<UserProfile> getMe();

  Future<void> updateProfile({required String fullName});
}
