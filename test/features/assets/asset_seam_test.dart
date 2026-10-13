import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/assets/data/asset_repository.dart';
import 'package:finanzapp_v2/features/assets/data/http_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_asset_repository.dart';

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
  test('FZ_DS_ASSETS=http selects the Http asset implementation', () {
    final AssetRepository asset = _container(
      flags: DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.assets: 'http'},
      ),
    ).read(assetRepositoryProvider);
    expect(asset, isA<HttpAssetRepository>());
  });

  test('default flags select the Supabase asset implementation', () {
    final AssetRepository asset = _container().read(assetRepositoryProvider);
    expect(asset, isA<SupabaseAssetRepository>());
  });

  test('the fake implements the interface without a transport', () async {
    final AssetRepository asset = FakeAssetRepository();
    expect(await asset.getAssets(), isEmpty);
  });
}
