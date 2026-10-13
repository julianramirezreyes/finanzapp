import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../asset_contract.dart';

/// Drives [SupabaseAssetRepository] through a [FakeSupabaseHttp] transport.
class SupabaseAssetDriver implements AssetContractDriver {
  @override
  String get name => 'SupabaseAssetRepository';

  @override
  String? get skipReason => null;

  Future<AssetRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseAssetRepository(fake.client);
  }

  @override
  Future<AssetRepository> withAssets(List<Asset> assets) =>
      _repo(FakeResponse.json(assets.map(assetWireJson).toList()));

  @override
  Future<AssetRepository> accepting() => _repo(FakeResponse.json(null));

  /// `fz_update_asset` answers null and `fz_delete_asset` nothing when no
  /// asset of the caller matches.
  @override
  Future<AssetRepository> unknownId() => _repo(FakeResponse.json(null));

  @override
  Future<AssetRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
