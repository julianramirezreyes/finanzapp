import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/http_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/history/data/history_repository.dart';
import 'package:finanzapp_v2/features/history/data/http_history_repository.dart';
import 'package:finanzapp_v2/features/history/data/supabase_history_repository.dart';
import 'package:finanzapp_v2/features/tax/data/http_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/data/tax_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_automation_repository.dart';
import '../../support/fakes/fake_history_repository.dart';
import '../../support/fakes/fake_tax_repository.dart';

class _FixedDioNotifier extends DioClientNotifier {
  _FixedDioNotifier(this._dio);
  final Dio _dio;
  @override
  Dio build() => _dio;
}

ProviderContainer _container({DataSourceFlags? flags}) {
  final adapter = FakeDioAdapter(statusCode: 200, responseList: []);
  final container = ProviderContainer(
    overrides: [
      supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      dioProvider.overrideWith(() => _FixedDioNotifier(buildFakeDio(adapter))),
      if (flags != null) dataSourceFlagsProvider.overrideWithValue(flags),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test(
    'default flags select Supabase for automation, tax and history',
    () {
      final container = _container();
      final AutomationRepository automation = container.read(
        automationRepositoryProvider,
      );
      final TaxRepository tax = container.read(taxRepositoryProvider);
      final HistoryRepository history = container.read(
        historyRepositoryProvider,
      );
      expect(automation, isA<SupabaseAutomationRepository>());
      expect(tax, isA<SupabaseTaxRepository>());
      expect(history, isA<SupabaseHistoryRepository>());
    },
  );

  test('FZ_DS_AUTOMATION=http selects the Http implementation', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.automation: 'http'},
      ),
    );
    expect(
      container.read(automationRepositoryProvider),
      isA<HttpAutomationRepository>(),
    );
    expect(container.read(taxRepositoryProvider), isA<SupabaseTaxRepository>());
  });

  test('FZ_DS_TAX=http selects the Http implementation', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.tax: 'http'},
      ),
    );
    expect(container.read(taxRepositoryProvider), isA<HttpTaxRepository>());
    expect(
      container.read(automationRepositoryProvider),
      isA<SupabaseAutomationRepository>(),
    );
  });

  test('FZ_DS_HISTORY=http selects the Http implementation', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.history: 'http'},
      ),
    );
    expect(
      container.read(historyRepositoryProvider),
      isA<HttpHistoryRepository>(),
    );
    expect(container.read(taxRepositoryProvider), isA<SupabaseTaxRepository>());
  });

  test('explicit supabase flag still selects Supabase for tax and history', () {
    DataSourceFlags only(RepoKey key) =>
        DataSourceFlags.resolve(all: '', byKey: {key: 'supabase'});

    final tax = _container(flags: only(RepoKey.tax));
    expect(tax.read(taxRepositoryProvider), isA<SupabaseTaxRepository>());

    final history = _container(flags: only(RepoKey.history));
    expect(
      history.read(historyRepositoryProvider),
      isA<SupabaseHistoryRepository>(),
    );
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
