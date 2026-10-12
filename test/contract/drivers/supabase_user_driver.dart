import 'package:finanzapp_v2/features/auth/data/supabase_user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../user_contract.dart';

/// Drives [SupabaseUserRepository] through a [FakeSupabaseHttp] transport.
class SupabaseUserDriver implements UserContractDriver {
  @override
  String get name => 'SupabaseUserRepository';

  @override
  String? get skipReason => null;

  Future<UserRepository> _repo(FakeResponse reply, {String? userId}) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs(userId ?? 'u-session');
    return SupabaseUserRepository(fake.client);
  }

  @override
  Future<UserRepository> withProfile(UserProfile profile) => _repo(
    FakeResponse.json([
      {
        'id': profile.id,
        'email': profile.email,
        'full_name': profile.fullName,
        'created_at': '2026-01-01T00:00:00+00:00',
      },
    ]),
    userId: profile.id,
  );

  @override
  Future<UserRepository> withoutProfile() => _repo(FakeResponse.json([]));

  @override
  Future<UserRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
