import 'package:finanzapp_v2/features/automation/data/http_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';

import '../../support/fake_dio_adapter.dart';
import '../automation_contract.dart';

/// Drives [HttpAutomationRepository] through a [FakeDioAdapter] transport.
class HttpAutomationDriver implements AutomationContractDriver {
  @override
  String get name => 'HttpAutomationRepository';

  @override
  String? get skipReason => null;

  AutomationRepository _repo(FakeDioAdapter adapter) =>
      HttpAutomationRepository(buildFakeDio(adapter));

  @override
  Future<AutomationRepository> withPayments(
    List<RecurringPayment> payments,
  ) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: payments.map(paymentWireJson).toList(),
    ),
  );

  @override
  Future<AutomationRepository> withPending(List<RecurringPayment> payments) =>
      withPayments(payments);

  @override
  Future<AutomationRepository> storing(RecurringPayment payment) async => _repo(
    FakeDioAdapter(statusCode: 200, responseJson: paymentWireJson(payment)),
  );

  @override
  Future<AutomationRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  /// Go answers 500 with an English message for a payment that is not due.
  @override
  Future<AutomationRepository> notDue() async => _repo(
    FakeDioAdapter(statusCode: 500, responseText: 'payment is not due yet\n'),
  );

  /// Go answers 500 "payment not found or unauthorized".
  @override
  Future<AutomationRepository> foreign() async => _repo(
    FakeDioAdapter(
      statusCode: 500,
      responseText: 'payment not found or unauthorized\n',
    ),
  );

  @override
  Future<AutomationRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
