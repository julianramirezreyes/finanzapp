import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/http_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_vault_repository.dart';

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
  test('FZ_DS_VAULT=http selects the Http vault implementation', () {
    final container = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.vault: 'http'},
      ),
    );
    final VaultRepository vault = container.read(vaultRepositoryProvider);
    expect(vault, isA<HttpVaultRepository>());
  });

  test('default flags select the Supabase vault implementation', () {
    final container = _container();
    expect(
      container.read(vaultRepositoryProvider),
      isA<SupabaseVaultRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final VaultRepository vault = FakeVaultRepository();
    expect(await vault.getVaultItems('a'), isEmpty);
  });

  group('HttpVaultRepository.deleteVaultItem failures', () {
    test(
      '409 maps to HasMovementsFailure keeping the server message',
      () async {
        final adapter = FakeDioAdapter(
          statusCode: 409,
          responseText:
              'No puedes eliminar una tarjeta con movimientos asociados\n',
        );
        final repo = HttpVaultRepository(buildFakeDio(adapter));
        await expectLater(
          repo.deleteVaultItem('acc-1', 'card-1'),
          throwsA(
            isA<HasMovementsFailure>().having(
              (f) => f.message,
              'message',
              'No puedes eliminar una tarjeta con movimientos asociados',
            ),
          ),
        );
      },
    );

    test('non-409 errors map to a DataFailure, not a DioException', () async {
      final adapter = FakeDioAdapter(statusCode: 500, responseJson: {});
      final repo = HttpVaultRepository(buildFakeDio(adapter));
      await expectLater(
        repo.deleteVaultItem('acc-1', 'card-1'),
        throwsA(isA<DataFailure>()),
      );
    });
  });
}
