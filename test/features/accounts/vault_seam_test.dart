import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_vault_repository.dart';

void main() {
  test('the provider yields the Supabase vault implementation', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    expect(
      container.read(vaultRepositoryProvider),
      isA<SupabaseVaultRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final VaultRepository vault = FakeVaultRepository();
    expect(await vault.getVaultItems('a'), isEmpty);
  });
}
