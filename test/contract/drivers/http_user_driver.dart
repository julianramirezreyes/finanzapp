import 'package:finanzapp_v2/features/auth/data/http_user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../user_contract.dart';

/// Drives [HttpUserRepository] through a [FakeDioAdapter] transport.
class HttpUserDriver implements UserContractDriver {
  @override
  String get name => 'HttpUserRepository';

  @override
  String? get skipReason => null;

  @override
  Future<UserRepository> withProfile(UserProfile profile) async {
    final adapter = FakeDioAdapter(
      statusCode: 200,
      responseJson: {
        'id': profile.id,
        'email': profile.email,
        'full_name': profile.fullName,
      },
    );
    return HttpUserRepository(buildFakeDio(adapter));
  }

  @override
  Future<UserRepository> withoutProfile() async {
    final adapter = FakeDioAdapter(
      statusCode: 404,
      responseText: 'User profile not synced',
    );
    return HttpUserRepository(buildFakeDio(adapter));
  }

  @override
  Future<UserRepository> failing() async {
    final adapter = FakeDioAdapter(statusCode: 500, responseJson: {});
    return HttpUserRepository(buildFakeDio(adapter));
  }
}
