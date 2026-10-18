import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_transaction_repository.dart';

void main() {
  test('the provider yields the Supabase transaction implementation', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    expect(
      container.read(transactionRepositoryProvider),
      isA<SupabaseTransactionRepository>(),
    );
  });

  test('the fake implements the interface without a transport', () async {
    final TransactionRepository repo = FakeTransactionRepository();
    expect(await repo.getTransactions(), isEmpty);
  });
}
