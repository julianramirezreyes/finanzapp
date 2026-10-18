import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';

final taxRepositoryProvider = Provider<TaxRepository>((ref) {
  return SupabaseTaxRepository(ref.watch(supabaseClientProvider));
});

final taxStatusProvider = FutureProvider.family<TaxStatus, int>((
  ref,
  year,
) async {
  return ref.watch(taxRepositoryProvider).getTaxStatus(year);
});
