import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/http_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';

final pocketRepositoryProvider = Provider<PocketRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.accounts)) {
    DataSource.http => HttpPocketRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabasePocketRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});

// Provider para obtener bolsillos de una cuenta
final pocketsProvider = FutureProvider.family<List<Pocket>, String>((
  ref,
  accountId,
) async {
  final repository = ref.watch(pocketRepositoryProvider);
  return repository.getPockets(accountId);
});
