import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_account_repository.dart';
import '../../support/fakes/fake_pocket_repository.dart';

void main() {
  test('the providers yield the Supabase account and pocket impls', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    final AccountRepository account = container.read(accountRepositoryProvider);
    final PocketRepository pocket = container.read(pocketRepositoryProvider);
    expect(account, isA<SupabaseAccountRepository>());
    expect(pocket, isA<SupabasePocketRepository>());
  });

  test('fakes implement the interfaces without a transport', () async {
    final AccountRepository account = FakeAccountRepository();
    final PocketRepository pocket = FakePocketRepository();
    expect(await account.getAccounts(), isEmpty);
    expect(await pocket.getPockets('a'), isEmpty);
  });
}
