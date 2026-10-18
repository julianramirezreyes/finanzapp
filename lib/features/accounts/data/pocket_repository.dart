import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';

final pocketRepositoryProvider = Provider<PocketRepository>((ref) {
  return SupabasePocketRepository(ref.watch(supabaseClientProvider));
});

// Provider para obtener bolsillos de una cuenta
final pocketsProvider = FutureProvider.family<List<Pocket>, String>((
  ref,
  accountId,
) async {
  final repository = ref.watch(pocketRepositoryProvider);
  return repository.getPockets(accountId);
});
