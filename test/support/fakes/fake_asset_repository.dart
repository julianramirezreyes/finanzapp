import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

/// In-memory [AssetRepository] for UI tests: transport independent.
class FakeAssetRepository implements AssetRepository {
  FakeAssetRepository({List<Asset> assets = const []})
    : assets = List<Asset>.of(assets);

  final List<Asset> assets;

  @override
  Future<List<Asset>> getAssets() async => List<Asset>.of(assets);

  @override
  Future<void> createAsset(
    String name,
    double value,
    String type,
    bool isTaxable,
  ) async {}

  @override
  Future<void> updateAsset(
    String id,
    String name,
    double value,
    String type,
    bool isTaxable,
  ) async {}

  @override
  Future<void> deleteAsset(String id) async {}
}
