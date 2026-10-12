import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/features/transactions/data/http_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

final transactionRepositoryProvider = Provider<TransactionRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.transactions)) {
    DataSource.http => HttpTransactionRepository(ref.watch(dioProvider)),
    DataSource.supabase => throw UnimplementedError(
      'SupabaseTransactionRepository is not implemented yet (C3)',
    ),
  };
});
