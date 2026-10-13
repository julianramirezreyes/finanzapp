import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';

import '../../support/fake_supabase_http.dart';
import '../automation_contract.dart';

/// Drives [SupabaseAutomationRepository] through a [FakeSupabaseHttp]
/// transport.
class SupabaseAutomationDriver implements AutomationContractDriver {
  @override
  String get name => 'SupabaseAutomationRepository';

  @override
  String? get skipReason => null;

  Future<AutomationRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseAutomationRepository(fake.client);
  }

  /// The full list is a table select: plain `YYYY-MM-DD` dates.
  @override
  Future<AutomationRepository> withPayments(List<RecurringPayment> payments) =>
      _repo(FakeResponse.json(payments.map(paymentTableJson).toList()));

  /// The pending RPC answers the Go shape (RFC 3339 dates).
  @override
  Future<AutomationRepository> withPending(List<RecurringPayment> payments) =>
      _repo(FakeResponse.json(payments.map(paymentWireJson).toList()));

  /// create/update RPCs answer the stored row in the Go shape.
  @override
  Future<AutomationRepository> storing(RecurringPayment payment) =>
      _repo(FakeResponse.json(paymentWireJson(payment)));

  /// execute answers the new transaction id; delete answers nothing.
  @override
  Future<AutomationRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<AutomationRepository> notDue() => _repo(
    FakeResponse.error(
      409,
      code: 'FZ409',
      message: 'El pago aún no vence. Próxima ejecución: 2026-07-01',
    ),
  );

  @override
  Future<AutomationRepository> foreign() => _repo(
    FakeResponse.error(
      403,
      code: 'FZ403',
      message: 'Pago recurrente no encontrado o sin acceso',
    ),
  );

  @override
  Future<AutomationRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
