import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';

/// Go API (Dio) implementation of [UserRepository].
class HttpUserRepository implements UserRepository {
  final Dio _dio;

  HttpUserRepository(this._dio);

  @override
  Future<UserProfile> getMe() async {
    try {
      final response = await _dio.get('/users/me');
      return UserProfile.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      throw Exception('Failed to fetch user: $e');
    }
  }

  @override
  Future<void> updateProfile({required String fullName}) async {
    try {
      await _dio.put('/users/me', data: {'full_name': fullName});
    } catch (e) {
      throw Exception('Failed to update profile: $e');
    }
  }

  /// The Go auth middleware provisions the user (idempotent JIT insert) on
  /// every request, so there is nothing to do here.
  @override
  Future<void> ensureProvisioned() async {}
}
