import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/http_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.accounts)) {
    DataSource.http => HttpAccountRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseAccountRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
