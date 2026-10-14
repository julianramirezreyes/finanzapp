import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';
import 'package:flutter_test/flutter_test.dart';

/// The period JSON both backends send (Go list item and `fz_list_periods`
/// element share key names; dates are `YYYY-MM-DDT00:00:00Z`).
Map<String, dynamic> periodWireJson(Period p) => {
  'id': p.id,
  'household_id': p.householdId,
  'year': p.year,
  'month': p.month,
  'start_date': p.startDate.toUtc().toIso8601String(),
  'end_date': p.endDate.toUtc().toIso8601String(),
  'status': p.status,
};

/// The settlement JSON both backends send (the Go `Settlement` and
/// `fz_get_settlement` share the keys `Settlement.fromJson` reads; money as
/// JSON numerics, empty parties as null).
Map<String, dynamic> settlementWireJson(Settlement s) => {
  'total_amount': s.totalAmount,
  'share_a': s.shareA,
  'share_b': s.shareB,
  'paid_by_a': s.paidByA,
  'paid_by_b': s.paidByB,
  'diff_a': s.diffA,
  'diff_b': s.diffB,
  'debtor_id': s.debtorId.isEmpty ? null : s.debtorId,
  'creditor_id': s.creditorId.isEmpty ? null : s.creditorId,
  'balance': s.balance,
};

/// Builds a [PeriodRepository] wired to a controllable backend double.
abstract class PeriodContractDriver {
  String get name;

  String? get skipReason => null;

  /// Non-null when this implementation intentionally differs from Go for a
  /// settle attempt on a LOCKED period (accepted delta 5, 2026-10-13).
  String? get lockedPeriodSkip => null;

  /// Non-null when this implementation intentionally differs from Go for
  /// creating a period that already exists (accepted delta 1, 2026-10-13).
  String? get existingPeriodSkip => null;

  Future<PeriodRepository> withPeriods(List<Period> periods);

  Future<PeriodRepository> withSettlement(Settlement settlement);

  /// A backend that accepts every mutation (create, settle / reopen).
  Future<PeriodRepository> accepting();

  /// A backend where the period already exists and `createPeriod` succeeds.
  Future<PeriodRepository> withExistingPeriod();

  /// A backend that refuses settling because the period is locked.
  Future<PeriodRepository> lockedPeriod();

  /// A backend that refuses the caller (not an active member).
  Future<PeriodRepository> forbidding();

  Future<PeriodRepository> failing();
}

Period _period(String id, int month, {String status = 'open'}) => Period(
  id: id,
  householdId: 'h-1',
  year: 2026,
  month: month,
  startDate: DateTime.utc(2026, month, 1),
  endDate: DateTime.utc(2026, month, 28),
  status: status,
);

/// Behavior every [PeriodRepository] implementation must satisfy.
void runPeriodContract(PeriodContractDriver driver) {
  group('${driver.name} satisfies the PeriodRepository contract', () {
    test('lists periods in the server order with every field', () async {
      final repo = await driver.withPeriods([
        _period('p-may', 5, status: 'settled'),
        _period('p-apr', 4),
      ]);

      final periods = await repo.getPeriods('h-1');

      expect(periods.map((p) => p.id), ['p-may', 'p-apr']);
      expect(periods.first.householdId, 'h-1');
      expect(periods.first.year, 2026);
      expect(periods.first.month, 5);
      expect(periods.first.status, 'settled');
      expect(periods.first.startDate, DateTime.utc(2026, 5, 1));
      expect(periods.first.endDate, DateTime.utc(2026, 5, 28));
    });

    test('no periods is an empty list', () async {
      final repo = await driver.withPeriods(const []);

      expect(await repo.getPeriods('h-1'), isEmpty);
    });

    test('maps every figure of the spec settlement', () async {
      final repo = await driver.withSettlement(
        Settlement(
          totalAmount: 1000000,
          shareA: 750000,
          shareB: 250000,
          paidByA: 400000,
          paidByB: 600000,
          diffA: -350000,
          diffB: 350000,
          debtorId: 'user-a',
          creditorId: 'user-b',
          balance: 350000,
        ),
      );

      final s = await repo.getSettlement('h-1', 'p-may');

      expect(s.totalAmount, 1000000);
      expect(s.shareA, 750000);
      expect(s.shareB, 250000);
      expect(s.paidByA, 400000);
      expect(s.paidByB, 600000);
      expect(s.diffA, -350000);
      expect(s.diffB, 350000);
      expect(s.debtorId, 'user-a');
      expect(s.creditorId, 'user-b');
      expect(s.balance, 350000);
    });

    test('a balanced settlement has empty debtor and creditor', () async {
      final repo = await driver.withSettlement(
        Settlement(
          totalAmount: 100,
          shareA: 50,
          shareB: 50,
          paidByA: 50,
          paidByB: 50,
          diffA: 0,
          diffB: 0,
          debtorId: '',
          creditorId: '',
          balance: 0,
        ),
      );

      final s = await repo.getSettlement('h-1', 'p-may');

      expect(s.debtorId, '');
      expect(s.creditorId, '');
      expect(s.balance, 0);
    });

    test('create and settle (toggle) complete', () async {
      final repo = await driver.accepting();

      await repo.createPeriod('h-1', 2026, 5);
      await repo.executeSettlement('h-1', 'p-may');
      await repo.executeSettlement('h-1', 'p-may');
    });

    test('creating an existing period is not an error', () async {
      final repo = await driver.withExistingPeriod();

      await repo.createPeriod('h-1', 2026, 5);
    }, skip: driver.existingPeriodSkip);

    test('settling a locked period is a PeriodClosedFailure', () async {
      final repo = await driver.lockedPeriod();

      expect(
        repo.executeSettlement('h-1', 'p-may'),
        throwsA(isA<PeriodClosedFailure>()),
      );
    }, skip: driver.lockedPeriodSkip);

    test('a refused caller surfaces as an exception on every call', () async {
      final repo = await driver.forbidding();

      expect(repo.getPeriods('h-1'), throwsException);
      expect(repo.createPeriod('h-1', 2026, 5), throwsException);
      expect(repo.getSettlement('h-1', 'p-may'), throwsException);
      expect(repo.executeSettlement('h-1', 'p-may'), throwsException);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getPeriods('h-1'), throwsException);
      expect(repo.getSettlement('h-1', 'p-may'), throwsException);
    });
  }, skip: driver.skipReason);
}
