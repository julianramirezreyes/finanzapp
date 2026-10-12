import 'package:finanzapp_v2/features/assets/domain/asset.dart';

/// Source-agnostic access to the user's assets.
abstract interface class AssetRepository {
  Future<List<Asset>> getAssets();

  Future<void> createAsset(
    String name,
    double value,
    String type,
    bool isTaxable,
  );

  Future<void> updateAsset(
    String id,
    String name,
    double value,
    String type,
    bool isTaxable,
  );

  Future<void> deleteAsset(String id);
}
