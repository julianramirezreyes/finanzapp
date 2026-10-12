import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';

/// Source-agnostic access to recurring payments.
abstract interface class AutomationRepository {
  Future<List<RecurringPayment>> getPendingPayments();

  Future<List<RecurringPayment>> getAllPayments();

  Future<void> executePayment(String id);

  Future<RecurringPayment> createPayment(RecurringPayment payment);

  Future<RecurringPayment> updatePayment(RecurringPayment payment);

  Future<void> deletePayment(String id);
}
