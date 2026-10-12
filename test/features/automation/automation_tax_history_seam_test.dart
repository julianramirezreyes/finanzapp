import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/http_automation_repository.dart';
import 'package:finanzapp_v2/features/history/data/history_repository.dart';
import 'package:finanzapp_v2/features/history/data/http_history_repository.dart';
import 'package:finanzapp_v2/features/tax/data/http_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/data/tax_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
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
      dioProvider.overrideWith(() => _FixedDioNotifier(buildFakeDio(adapter))),
      if (flags != null) dataSourceFlagsProvider.overrideWithValue(flags),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('default flags select the Http implementations', () {
    final container = _container();
    final AutomationRepository automation = container.read(
      automationRepositoryProvider,
    );
    final TaxRepository tax = container.read(taxRepositoryProvider);
    final HistoryRepository history = container.read(historyRepositoryProvider);
    expect(automation, isA<HttpAutomationRepository>());
    expect(tax, isA<HttpTaxRepository>());
    expect(history, isA<HttpHistoryRepository>());
  });

  test('each supabase flag is guarded independently until its phase', () {
    DataSourceFlags only(RepoKey key) =>
        DataSourceFlags.resolve(all: '', byKey: {key: 'supabase'});

    final automation = _container(flags: only(RepoKey.automation));
    expect(
      () => automation.read(automationRepositoryProvider),
      throwsA(isA<UnimplementedError>()),
    );
    expect(automation.read(taxRepositoryProvider), isA<HttpTaxRepository>());

    final tax = _container(flags: only(RepoKey.tax));
    expect(
      () => tax.read(taxRepositoryProvider),
      throwsA(isA<UnimplementedError>()),
    );

    final history = _container(flags: only(RepoKey.history));
    expect(
      () => history.read(historyRepositoryProvider),
      throwsA(isA<UnimplementedError>()),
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
