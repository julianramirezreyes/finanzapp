import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/http_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

final transactionRepositoryProvider = Provider<TransactionRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.transactions)) {
    DataSource.http => HttpTransactionRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseTransactionRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
