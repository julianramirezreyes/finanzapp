import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/http_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/http_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_budget_config_repository.dart';
import '../../support/fakes/fake_budget_repository.dart';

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
  test('FZ_DS_BUDGETS=http selects the Http budget implementations', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.budgets: 'http'},
      ),
    );
    final BudgetRepository budget = container.read(budgetRepositoryProvider);
    final BudgetConfigRepository config = container.read(
      budgetConfigRepositoryProvider,
    );
    expect(budget, isA<HttpBudgetRepository>());
    expect(config, isA<HttpBudgetConfigRepository>());
  });

  test('default flags select the Supabase budget implementations', () {
    final container = _container();
    expect(
      container.read(budgetRepositoryProvider),
      isA<SupabaseBudgetRepository>(),
    );
    expect(
      container.read(budgetConfigRepositoryProvider),
      isA<SupabaseBudgetConfigRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final BudgetRepository budget = FakeBudgetRepository();
    final BudgetConfigRepository config = FakeBudgetConfigRepository();
    expect(await budget.getBudgets(), isEmpty);
    expect((await config.getConfig('personal')).id, '');
  });

  group('HttpBudgetConfigRepository.getConfig', () {
    test('404 means "no config yet" and returns an empty config', () async {
      final repo = HttpBudgetConfigRepository(
        buildFakeDio(FakeDioAdapter(statusCode: 404, responseText: 'nope')),
      );
      final config = await repo.getConfig('personal', householdId: 'hh-1');
      expect(config.id, '');
      expect(config.householdId, 'hh-1');
    });
  });

  group('HttpBudgetRepository.reorderBudgets failures', () {
    test('409 maps to ConflictFailure carrying the server message', () async {
      final repo = HttpBudgetRepository(
        buildFakeDio(
          FakeDioAdapter(
            statusCode: 409,
            responseText: 'budget reorder: stale state',
          ),
        ),
      );
      await expectLater(
        repo.reorderBudgets(const []),
        throwsA(
          isA<ConflictFailure>().having(
            (f) => f.message,
            'message',
            'budget reorder: stale state',
          ),
        ),
      );
    });

    test('other failures are DataFailures but never ConflictFailure', () async {
      final repo = HttpBudgetRepository(
        buildFakeDio(
          FakeDioAdapter(statusCode: 500, responseText: 'server error'),
        ),
      );
      await expectLater(
        repo.reorderBudgets(const []),
        throwsA(allOf(isA<DataFailure>(), isNot(isA<ConflictFailure>()))),
      );
    });
  });
}
