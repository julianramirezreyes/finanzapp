import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';

/// In-memory [AutomationRepository] for UI tests: transport independent.
class FakeAutomationRepository implements AutomationRepository {
  FakeAutomationRepository({
    List<RecurringPayment> payments = const [],
    List<RecurringPayment> pending = const [],
  }) : payments = List<RecurringPayment>.of(payments),
       pending = List<RecurringPayment>.of(pending);

  final List<RecurringPayment> payments;
  final List<RecurringPayment> pending;

  final List<String> executed = [];
  final List<String> deleted = [];
  final List<RecurringPayment> created = [];
  final List<RecurringPayment> updated = [];

  @override
  Future<List<RecurringPayment>> getPendingPayments() async =>
      List<RecurringPayment>.of(pending);

  @override
  Future<List<RecurringPayment>> getAllPayments() async =>
      List<RecurringPayment>.of(payments);

  @override
  Future<void> executePayment(String id) async {
    executed.add(id);
  }

  @override
  Future<RecurringPayment> createPayment(RecurringPayment payment) async {
    created.add(payment);
    return payment;
  }

  @override
  Future<RecurringPayment> updatePayment(RecurringPayment payment) async {
    updated.add(payment);
    return payment;
  }

  @override
  Future<void> deletePayment(String id) async {
    deleted.add(id);
  }
}
