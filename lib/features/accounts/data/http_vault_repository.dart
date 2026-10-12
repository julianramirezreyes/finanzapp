import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/data/dio_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';

/// Go API (Dio) implementation of [VaultRepository].
class HttpVaultRepository implements VaultRepository {
  final Dio _dio;

  HttpVaultRepository(this._dio);

  @override
  Future<List<VaultItem>> getVaultItems(String accountId) async {
    try {
      final response = await _dio.get('/accounts/$accountId/vault');
      return (response.data as List).map((e) => VaultItem.fromJson(e)).toList();
    } catch (e) {
      throw Exception('Failed to fetch vault items: $e');
    }
  }

  @override
  Future<void> createVaultItem(
    String accountId,
    String title,
    String data,
    bool isCard,
  ) async {
    try {
      await _dio.post(
        '/accounts/$accountId/vault',
        data: {'title': title, 'data': data, 'is_card': isCard},
      );
    } catch (e) {
      throw Exception('Failed to create vault item: $e');
    }
  }

  @override
  Future<void> deleteVaultItem(String accountId, String itemId) async {
    try {
      await _dio.delete('/accounts/$accountId/vault/$itemId');
    } on DioException catch (e) {
      // 409 means the card has movements; the UI offers settle & archive.
      throw mapDioError(e, conflictIsHasMovements: true);
    } catch (e) {
      throw Exception('Failed to delete vault item: $e');
    }
  }

  /// Drives the card's derived debt to zero without moving cash — the backend
  /// writes a forgiveness row (exclude_from_balance). Returns the settled amount.
  @override
  Future<double> settleCardDebt(String accountId, String itemId) async {
    try {
      final response = await _dio.post(
        '/accounts/$accountId/vault/$itemId/settle',
      );
      final amount = (response.data?['settled_amount'] as num?)?.toDouble();
      return amount ?? 0.0;
    } catch (e) {
      throw Exception('Failed to settle card debt: $e');
    }
  }

  /// Archives (soft-deletes) the card so it disappears from the vault and the
  /// debt rollups, without destroying its transaction history.
  @override
  Future<void> archiveCard(String accountId, String itemId) async {
    try {
      await _dio.post('/accounts/$accountId/vault/$itemId/archive');
    } catch (e) {
      throw Exception('Failed to archive card: $e');
    }
  }

  @override
  Future<void> updateVaultItem(
    String accountId,
    String itemId,
    String title,
    String data,
    bool isCard,
  ) async {
    try {
      await _dio.put(
        '/accounts/$accountId/vault/$itemId',
        data: {'title': title, 'data': data, 'is_card': isCard},
      );
    } catch (e) {
      throw Exception('Failed to update vault item: $e');
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getVaultDebtSummary(
    String accountId,
  ) async {
    try {
      final response = await _dio.get('/accounts/$accountId/vault/debt');
      return (response.data as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (e) {
      throw Exception('Failed to fetch vault debt summary: $e');
    }
  }
}
