import 'package:finanzapp_v2/features/assets/data/http_asset_repository.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../asset_contract.dart';

/// Drives [HttpAssetRepository] through a [FakeDioAdapter] transport.
class HttpAssetDriver implements AssetContractDriver {
  @override
  String get name => 'HttpAssetRepository';

  @override
  String? get skipReason => null;

  AssetRepository _repo(FakeDioAdapter adapter) =>
      HttpAssetRepository(buildFakeDio(adapter));

  @override
  Future<AssetRepository> withAssets(List<Asset> assets) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: assets.map(assetWireJson).toList(),
    ),
  );

  @override
  Future<AssetRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  /// The Go API answers 200 even when no row matched.
  @override
  Future<AssetRepository> unknownId() => accepting();

  @override
  Future<AssetRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
