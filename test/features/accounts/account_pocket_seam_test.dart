import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/features/accounts/data/account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/http_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/http_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fakes/fake_account_repository.dart';
import '../../support/fakes/fake_pocket_repository.dart';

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
  test('default flags select the Http account and pocket implementations', () {
    final container = _container();
    final AccountRepository account = container.read(accountRepositoryProvider);
    final PocketRepository pocket = container.read(pocketRepositoryProvider);
    expect(account, isA<HttpAccountRepository>());
    expect(pocket, isA<HttpPocketRepository>());
  });

  test('supabase flag is not implemented yet (guarded until C2)', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: {RepoKey.accounts: 'supabase'},
      ),
    );
    expect(
      () => container.read(accountRepositoryProvider),
      throwsA(isA<UnimplementedError>()),
    );
    expect(
      () => container.read(pocketRepositoryProvider),
      throwsA(isA<UnimplementedError>()),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final AccountRepository account = FakeAccountRepository();
    final PocketRepository pocket = FakePocketRepository();
    expect(await account.getAccounts(), isEmpty);
    expect(await pocket.getPockets('a'), isEmpty);
  });
}
