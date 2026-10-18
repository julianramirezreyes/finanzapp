import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return SupabaseAccountRepository(ref.watch(supabaseClientProvider));
});
