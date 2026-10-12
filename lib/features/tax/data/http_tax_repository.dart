import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';

/// Go API (Dio) implementation of [TaxRepository].
class HttpTaxRepository implements TaxRepository {
  final Dio _dio;

  HttpTaxRepository(this._dio);

  @override
  Future<TaxStatus> getTaxStatus(int year) async {
    try {
      final response = await _dio.get(
        '/tax/status',
        queryParameters: {'year': year},
      );
      return TaxStatus.fromJson(response.data);
    } catch (e) {
      throw Exception('Failed to fetch tax status: $e');
    }
  }

  @override
  Future<void> updateUvtValue(int year, double newValue) async {
    try {
      await _dio.put('/tax/uvt', data: {'year': year, 'uvt_value': newValue});
    } catch (e) {
      throw Exception('Failed to update UVT value: $e');
    }
  }
}
