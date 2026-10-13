import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/assets/data/http_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

final assetRepositoryProvider = Provider<AssetRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.assets)) {
    DataSource.http => HttpAssetRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseAssetRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});

final assetsListProvider = FutureProvider<List<Asset>>((ref) async {
  return ref.watch(assetRepositoryProvider).getAssets();
});
