import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/auth/data/supabase_user_repository.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_user_repository.dart';

void main() {
  test('the provider yields the Supabase user implementation', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    expect(
      container.read(userRepositoryProvider),
      isA<SupabaseUserRepository>(),
    );
  });

  test('the fake implements the interface without a transport', () async {
    final UserRepository repo = FakeUserRepository();
    expect((await repo.getMe()).id, 'user-1');
  });
}
