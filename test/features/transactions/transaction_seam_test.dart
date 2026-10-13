import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/http_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_transaction_repository.dart';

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
      supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      if (flags != null) dataSourceFlagsProvider.overrideWithValue(flags),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test(
    'FZ_DS_TRANSACTIONS=http selects the Http transaction implementation',
    () {
      final TransactionRepository repo = _container(
        flags: DataSourceFlags.resolve(
          all: '',
          byKey: const {RepoKey.transactions: 'http'},
        ),
      ).read(transactionRepositoryProvider);
      expect(repo, isA<HttpTransactionRepository>());
    },
  );

  test('default flags select the Supabase transaction implementation', () {
    final container = _container();
    expect(
      container.read(transactionRepositoryProvider),
      isA<SupabaseTransactionRepository>(),
    );
  });

  test('the fake implements the interface without a transport', () async {
    final TransactionRepository repo = FakeTransactionRepository();
    expect(await repo.getTransactions(), isEmpty);
  });
}
