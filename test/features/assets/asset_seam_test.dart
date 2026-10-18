import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/assets/data/asset_repository.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_asset_repository.dart';

void main() {
  test('the provider yields the Supabase asset implementation', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
      ],
    );
    addTearDown(container.dispose);
    expect(
      container.read(assetRepositoryProvider),
      isA<SupabaseAssetRepository>(),
    );
  });

  test('the fake implements the interface without a transport', () async {
    final AssetRepository asset = FakeAssetRepository();
    expect(await asset.getAssets(), isEmpty);
  });
}
