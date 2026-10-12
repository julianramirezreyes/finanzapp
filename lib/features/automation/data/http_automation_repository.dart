import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';

/// Go API (Dio) implementation of [AutomationRepository].
class HttpAutomationRepository implements AutomationRepository {
  final Dio _dio;

  HttpAutomationRepository(this._dio);

  @override
  Future<List<RecurringPayment>> getPendingPayments() async {
    try {
      final response = await _dio.get('/automation/pending');
      final List<dynamic> list = response.data;
      return list.map((e) => RecurringPayment.fromJson(e)).toList();
    } catch (e) {
      throw Exception('Failed to fetch pending payments: $e');
    }
  }

  @override
  Future<List<RecurringPayment>> getAllPayments() async {
    try {
      final response = await _dio.get('/automation/payments');
      final List<dynamic> list = response.data;
      return list.map((e) => RecurringPayment.fromJson(e)).toList();
    } catch (e) {
      throw Exception('Failed to fetch payments: $e');
    }
  }

  @override
  Future<void> executePayment(String id) async {
    try {
      await _dio.post('/automation/execute/$id');
    } catch (e) {
      throw Exception('Failed to execute payment: $e');
    }
  }

  @override
  Future<RecurringPayment> createPayment(RecurringPayment payment) async {
    try {
      final response = await _dio.post(
        '/automation/payments',
        data: payment.toJson(),
      );
      return RecurringPayment.fromJson(response.data);
    } catch (e) {
      throw Exception('Failed to create payment: $e');
    }
  }

  @override
  Future<RecurringPayment> updatePayment(RecurringPayment payment) async {
    try {
      final response = await _dio.put(
        '/automation/payments/${payment.id}',
        data: payment.toJson(),
      );
      return RecurringPayment.fromJson(response.data);
    } catch (e) {
      throw Exception('Failed to update payment: $e');
    }
  }

  @override
  Future<void> deletePayment(String id) async {
    try {
      await _dio.delete('/automation/payments/$id');
    } catch (e) {
      throw Exception('Failed to delete payment: $e');
    }
  }
}
