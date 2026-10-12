import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/auth/data/http_user_repository.dart';
import 'package:finanzapp_v2/features/auth/data/supabase_user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/auth/domain/user_repository.dart';

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.user)) {
    DataSource.http => HttpUserRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseUserRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});
