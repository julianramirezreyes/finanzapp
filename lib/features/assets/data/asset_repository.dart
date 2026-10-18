import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

final assetRepositoryProvider = Provider<AssetRepository>((ref) {
  return SupabaseAssetRepository(ref.watch(supabaseClientProvider));
});

final assetsListProvider = FutureProvider<List<Asset>>((ref) async {
  return ref.watch(assetRepositoryProvider).getAssets();
});
