import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/automation/data/http_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';

final automationRepositoryProvider = Provider<AutomationRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.automation)) {
    DataSource.http => HttpAutomationRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseAutomationRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});

final pendingPaymentsProvider = FutureProvider<List<RecurringPayment>>((
  ref,
) async {
  return ref.watch(automationRepositoryProvider).getPendingPayments();
});

final allRecurringPaymentsProvider = FutureProvider<List<RecurringPayment>>((
  ref,
) async {
  return ref.watch(automationRepositoryProvider).getAllPayments();
});
