import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/history/domain/personal_history_summary.dart';
import 'package:finanzapp_v2/features/history/domain/history_repository.dart';

/// Go API (Dio) implementation of [HistoryRepository].
class HttpHistoryRepository implements HistoryRepository {
  final Dio _dio;

  HttpHistoryRepository(this._dio);

  @override
  Future<PersonalHistorySummary> getPersonalHistory({
    int? month,
    int? year,
  }) async {
    try {
      final response = await _dio.get(
        '/history/personal',
        queryParameters: {'month': month, 'year': year},
      );
      return PersonalHistorySummary.fromJson(response.data);
    } catch (e) {
      throw Exception('Failed to fetch personal history: $e');
    }
  }

  @override
  Future<YearlySummary> getYearlySummary({int? year}) async {
    try {
      final response = await _dio.get(
        '/history/yearly-summary',
        queryParameters: year != null ? {'year': year} : null,
      );
      return YearlySummary.fromJson(response.data);
    } catch (e) {
      throw Exception('Failed to fetch yearly summary: $e');
    }
  }
}
