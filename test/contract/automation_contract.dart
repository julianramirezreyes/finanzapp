import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an [AutomationRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class AutomationContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend stores [payments] (the full list read).
  Future<AutomationRepository> withPayments(List<RecurringPayment> payments);

  /// A repository whose backend reports [payments] as due today (the pending
  /// read).
  Future<AutomationRepository> withPending(List<RecurringPayment> payments);

  /// A repository whose backend accepts create/update and answers with the
  /// stored [payment].
  Future<AutomationRepository> storing(RecurringPayment payment);

  /// A repository whose backend accepts execute and delete.
  Future<AutomationRepository> accepting();

  /// A repository whose backend refuses to execute because the payment is not
  /// due (or is inactive). Nothing is written.
  Future<AutomationRepository> notDue();

  /// A repository whose backend refuses every write because the payment is
  /// not the caller's.
  Future<AutomationRepository> foreign();

  /// A repository whose backend rejects every call with a server error.
  Future<AutomationRepository> failing();
}

RecurringPayment paymentFixture(
  String id, {
  String frequency = 'monthly',
  double amount = 50000,
  String context = 'personal',
  String? householdId,
  bool isAutoConfirm = true,
  bool isActive = true,
}) => RecurringPayment(
  id: id,
  accountId: 'acc-1',
  context: context,
  householdId: householdId,
  category: 'utilities',
  description: 'internet',
  amount: amount,
  frequency: frequency,
  startDate: DateTime.utc(2026, 1, 1),
  nextExecutionDate: DateTime.utc(2026, 2, 1),
  isAutoConfirm: isAutoConfirm,
  isActive: isActive,
);

/// The Go JSON shape (RFC 3339 midnight UTC dates). The fz_* RPCs answer the
/// same shape.
Map<String, dynamic> paymentWireJson(RecurringPayment p) => {
  'id': p.id,
  'user_id': 'u-1',
  'account_id': p.accountId,
  'context': p.context,
  'household_id': p.householdId,
  'budget_id': p.budgetId,
  'category': p.category,
  'description': p.description,
  'amount': p.amount,
  'frequency': p.frequency,
  'start_date': '${_date(p.startDate)}T00:00:00Z',
  'next_date': '${_date(p.nextExecutionDate)}T00:00:00Z',
  'is_auto_confirm': p.isAutoConfirm,
  'is_active': p.isActive,
};

/// The table select shape (plain `YYYY-MM-DD` dates, nullable flags).
Map<String, dynamic> paymentTableJson(RecurringPayment p) => {
  ...paymentWireJson(p),
  'start_date': _date(p.startDate),
  'next_date': _date(p.nextExecutionDate),
};

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Behavior every [AutomationRepository] implementation must satisfy.
void runAutomationContract(AutomationContractDriver driver) {
  group('${driver.name} satisfies the AutomationRepository contract', () {
    test(
      'getAllPayments returns the stored payments as domain models',
      () async {
        final repo = await driver.withPayments([
          paymentFixture('rp-1'),
          paymentFixture(
            'rp-2',
            frequency: 'weekly',
            amount: 1234.5,
            context: 'household',
            householdId: 'hh-1',
            isAutoConfirm: false,
          ),
        ]);

        final all = await repo.getAllPayments();

        expect(all.map((p) => p.id), ['rp-1', 'rp-2']);
        expect(all.first.accountId, 'acc-1');
        expect(all.first.category, 'utilities');
        expect(all.first.description, 'internet');
        expect(all.first.amount, 50000);
        expect(all.first.frequency, 'monthly');
        expect(all.first.startDate, DateTime.utc(2026, 1, 1));
        expect(all.first.nextExecutionDate, DateTime.utc(2026, 2, 1));
        expect(all.first.isAutoConfirm, isTrue);
        expect(all.first.isActive, isTrue);
        expect(all.last.frequency, 'weekly');
        expect(all.last.amount, 1234.5);
        expect(all.last.context, 'household');
        expect(all.last.householdId, 'hh-1');
        expect(all.last.isAutoConfirm, isFalse);
      },
    );

    test('getAllPayments returns an empty list without payments', () async {
      final repo = await driver.withPayments(const []);

      expect(await repo.getAllPayments(), isEmpty);
    });

    test('getPendingPayments returns the due payments', () async {
      final repo = await driver.withPending([paymentFixture('rp-1')]);

      final pending = await repo.getPendingPayments();

      expect(pending.map((p) => p.id), ['rp-1']);
      expect(pending.single.nextExecutionDate, DateTime.utc(2026, 2, 1));
    });

    test(
      'getPendingPayments returns an empty list when nothing is due',
      () async {
        final repo = await driver.withPending(const []);

        expect(await repo.getPendingPayments(), isEmpty);
      },
    );

    test('createPayment returns the stored payment', () async {
      final stored = paymentFixture('rp-new');
      final repo = await driver.storing(stored);

      final created = await repo.createPayment(paymentFixture('ignored'));

      expect(created.id, 'rp-new');
      expect(created.amount, 50000);
      expect(created.isActive, isTrue);
      expect(created.nextExecutionDate, DateTime.utc(2026, 2, 1));
    });

    test('updatePayment returns the stored payment', () async {
      final stored = paymentFixture('rp-1', amount: 75000);
      final repo = await driver.storing(stored);

      final updated = await repo.updatePayment(paymentFixture('rp-1'));

      expect(updated.id, 'rp-1');
      expect(updated.amount, 75000);
    });

    test('execute and delete complete', () async {
      final repo = await driver.accepting();

      await repo.executePayment('rp-1');
      await repo.deletePayment('rp-1');
    });

    test('executing a payment that is not due is refused', () async {
      final repo = await driver.notDue();

      await expectLater(repo.executePayment('rp-1'), throwsException);
    });

    test('a payment of another user cannot be changed or run', () async {
      final repo = await driver.foreign();

      await expectLater(repo.executePayment('rp-x'), throwsException);
      await expectLater(
        repo.updatePayment(paymentFixture('rp-x')),
        throwsException,
      );
      await expectLater(repo.deletePayment('rp-x'), throwsException);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getPendingPayments(), throwsException);
      expect(repo.getAllPayments(), throwsException);
      expect(repo.executePayment('rp-1'), throwsException);
      expect(repo.createPayment(paymentFixture('rp-1')), throwsException);
      expect(repo.updatePayment(paymentFixture('rp-1')), throwsException);
      expect(repo.deletePayment('rp-1'), throwsException);
    });
  }, skip: driver.skipReason);
}
