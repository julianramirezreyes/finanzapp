import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/history/data/history_repository.dart';
import 'package:finanzapp_v2/features/history/data/supabase_history_repository.dart';
import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/data/tax_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_automation_repository.dart';
import '../../support/fakes/fake_history_repository.dart';
import '../../support/fakes/fake_tax_repository.dart';

void main() {
  test('the providers yield Supabase for automation, tax and history', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    final AutomationRepository automation = container.read(
      automationRepositoryProvider,
    );
    final TaxRepository tax = container.read(taxRepositoryProvider);
    final HistoryRepository history = container.read(historyRepositoryProvider);
    expect(automation, isA<SupabaseAutomationRepository>());
    expect(tax, isA<SupabaseTaxRepository>());
    expect(history, isA<SupabaseHistoryRepository>());
  });

  test('fakes implement the interfaces without a transport', () async {
    final AutomationRepository automation = FakeAutomationRepository();
    final TaxRepository tax = FakeTaxRepository();
    final HistoryRepository history = FakeHistoryRepository();
    expect(await automation.getAllPayments(), isEmpty);
    expect((await tax.getTaxStatus(2026)).year, 2026);
    expect((await history.getPersonalHistory()).count, 0);
  });
}
