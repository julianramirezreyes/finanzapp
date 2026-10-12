import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';

/// Go API (Dio) implementation of [AssetRepository].
class HttpAssetRepository implements AssetRepository {
  final Dio _dio;

  HttpAssetRepository(this._dio);

  @override
  Future<List<Asset>> getAssets() async {
    try {
      final response = await _dio.get('/assets');
      return (response.data as List).map((e) => Asset.fromJson(e)).toList();
    } catch (e) {
      throw Exception('Failed to fetch assets: $e');
    }
  }

  @override
  Future<void> createAsset(
    String name,
    double value,
    String type,
    bool isTaxable,
  ) async {
    try {
      await _dio.post(
        '/assets',
        data: {
          'name': name,
          'value': value,
          'type': type,
          'is_taxable': isTaxable,
        },
      );
    } catch (e) {
      throw Exception('Failed to create asset: $e');
    }
  }

  @override
  Future<void> updateAsset(
    String id,
    String name,
    double value,
    String type,
    bool isTaxable,
  ) async {
    try {
      await _dio.put(
        '/assets/$id',
        data: {
          'name': name,
          'value': value,
          'type': type,
          'is_taxable': isTaxable,
        },
      );
    } catch (e) {
      throw Exception('Failed to update asset: $e');
    }
  }

  @override
  Future<void> deleteAsset(String id) async {
    try {
      await _dio.delete('/assets/$id');
    } catch (e) {
      throw Exception('Failed to delete asset: $e');
    }
  }
}
