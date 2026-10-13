import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an [AssetRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class AssetContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend lists [assets].
  Future<AssetRepository> withAssets(List<Asset> assets);

  /// A repository whose backend accepts every write (create, update, delete).
  Future<AssetRepository> accepting();

  /// A repository whose backend finds no asset of the caller for the id it is
  /// asked to update or delete (missing or foreign): Go parity says this is a
  /// silent no-op.
  Future<AssetRepository> unknownId();

  /// A repository whose backend rejects every call with a server error.
  Future<AssetRepository> failing();
}

Asset assetFixture(
  String id, {
  double value = 45000000,
  String type = 'vehicle',
  bool taxable = true,
}) => Asset(
  id: id,
  userId: 'user-1',
  name: 'Asset $id',
  value: value,
  type: type,
  isTaxable: taxable,
  createdAt: DateTime.utc(2026, 3, 1, 10),
);

/// The wire shape both backends answer with.
Map<String, dynamic> assetWireJson(Asset a) => {
  'id': a.id,
  'user_id': a.userId,
  'name': a.name,
  'value': a.value,
  'type': a.type,
  'is_taxable': a.isTaxable,
  'created_at': '2026-03-01T10:00:00+00:00',
};

/// Behavior every [AssetRepository] implementation must satisfy.
void runAssetContract(AssetContractDriver driver) {
  group('${driver.name} satisfies the AssetRepository contract', () {
    test('getAssets returns the stored assets', () async {
      final repo = await driver.withAssets([
        assetFixture('a-1'),
        assetFixture('a-2', value: 1200.5, type: 'other', taxable: false),
      ]);

      final assets = await repo.getAssets();

      expect(assets.map((a) => a.id), ['a-1', 'a-2']);
      expect(assets.first.value, 45000000);
      expect(assets.first.type, 'vehicle');
      expect(assets.first.isTaxable, isTrue);
      expect(assets.last.value, 1200.5);
      expect(assets.last.isTaxable, isFalse);
      expect(assets.first.createdAt, DateTime.utc(2026, 3, 1, 10));
    });

    test('getAssets returns an empty list when there are none', () async {
      final repo = await driver.withAssets(const []);

      expect(await repo.getAssets(), isEmpty);
    });

    test('create, update and delete complete', () async {
      final repo = await driver.accepting();

      await repo.createAsset('Carro', 100.25, 'vehicle', true);
      await repo.updateAsset('a-1', 'Carro 2', 200, 'vehicle', false);
      await repo.deleteAsset('a-1');
    });

    test('updating or deleting an unknown id is a silent no-op', () async {
      final repo = await driver.unknownId();

      await repo.updateAsset('ghost', 'x', 1, 'other', true);
      await repo.deleteAsset('ghost');
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getAssets(), throwsException);
      expect(repo.createAsset('x', 1, 'other', false), throwsException);
      expect(repo.updateAsset('a-1', 'x', 1, 'other', false), throwsException);
      expect(repo.deleteAsset('a-1'), throwsException);
    });
  }, skip: driver.skipReason);
}
