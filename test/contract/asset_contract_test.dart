import 'asset_contract.dart';
import 'drivers/http_asset_driver.dart';
import 'drivers/supabase_asset_driver.dart';

/// Runs the shared [AssetRepository] contract against every implementation.
void main() {
  runAssetContract(HttpAssetDriver());
  runAssetContract(SupabaseAssetDriver());
}
