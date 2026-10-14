import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the backend knows for one month, in domain terms. Each driver turns
/// it into its own transport stub (the Go `{snapshot, items}` body or the
/// `fz_get_household_snapshot` JSON: same keys, numerics and ISO timestamps).
class SnapshotScenario {
  const SnapshotScenario({this.items = const []});

  final List<HouseholdItem> items;
}

Map<String, dynamic> snapshotWireJson(SnapshotScenario s) => {
  'snapshot': {
    'id': 's-1',
    'household_id': 'h-1',
    'year': 2026,
    'month': 5,
    'status': 'open',
    'total_income_a': 3000000,
    'total_income_b': 1000000,
    'total_expenses': 1000000,
    'balance': 3000000,
    'created_at': '2026-05-31T23:59:59.000000Z',
    'updated_at': '2026-06-01T00:00:00.000000Z',
  },
  'items': [
    for (final i in s.items)
      {
        'id': i.id,
        'snapshot_id': i.snapshotId,
        'original_transaction_id': i.originalTransactionId,
        'user_id': i.userId,
        'amount': i.amount,
        'type': i.type,
        'description': i.description,
        'category': i.category,
        'date': i.date.toUtc().toIso8601String(),
        'is_excluded': i.isExcluded,
        'created_at': '2026-05-31T23:59:59.000000Z',
      },
  ],
};

/// Builds a [HouseholdSnapshotRepository] wired to a controllable backend
/// double.
abstract class SnapshotContractDriver {
  String get name;

  String? get skipReason => null;

  Future<HouseholdSnapshotRepository> withSnapshot(SnapshotScenario scenario);

  /// A backend where the month has no snapshot yet.
  Future<HouseholdSnapshotRepository> withoutSnapshot();

  /// A backend that accepts every mutation; `syncSnapshot` answers [syncedId].
  Future<HouseholdSnapshotRepository> accepting(String syncedId);

  /// A backend whose period is settled: every mutation is refused.
  Future<HouseholdSnapshotRepository> settledPeriod();

  Future<HouseholdSnapshotRepository> forbidding();

  Future<HouseholdSnapshotRepository> failing();
}

/// Behavior every [HouseholdSnapshotRepository] implementation must satisfy.
void runSnapshotContract(SnapshotContractDriver driver) {
  group(
    '${driver.name} satisfies the HouseholdSnapshotRepository contract',
    () {
      test(
        'returns the typed snapshot and its items in server order',
        () async {
          final repo = await driver.withSnapshot(
            SnapshotScenario(
              items: [
                HouseholdItem(
                  id: 'i-1',
                  snapshotId: 's-1',
                  originalTransactionId: 'tx-1',
                  userId: 'user-a',
                  amount: 400000.25,
                  type: 'expense',
                  description: 'Mercado',
                  category: 'Comida',
                  date: DateTime.utc(2026, 5, 31, 23, 59, 59),
                  isExcluded: false,
                ),
                HouseholdItem(
                  id: 'i-2',
                  snapshotId: 's-1',
                  amount: 3000000,
                  type: 'income',
                  date: DateTime.utc(2026, 5, 1),
                  isExcluded: true,
                ),
              ],
            ),
          );

          final result = await repo.getSnapshot('h-1', 2026, 5);

          final snapshot = result['snapshot'] as HouseholdSnapshot;
          final items = result['items'] as List<HouseholdItem>;
          expect(snapshot.id, 's-1');
          expect(snapshot.householdId, 'h-1');
          expect(snapshot.year, 2026);
          expect(snapshot.month, 5);
          expect(snapshot.status, 'open');
          expect(snapshot.totalIncomeA, 3000000);
          expect(snapshot.totalIncomeB, 1000000);
          expect(snapshot.totalExpenses, 1000000);
          expect(snapshot.balance, 3000000);
          expect(items.map((i) => i.id), ['i-1', 'i-2']);
          expect(items.first.amount, 400000.25);
          expect(items.first.userId, 'user-a');
          expect(items.first.description, 'Mercado');
          expect(items.first.category, 'Comida');
          expect(items.first.date, DateTime.utc(2026, 5, 31, 23, 59, 59));
          expect(items.last.userId, isNull);
          expect(items.last.description, isNull);
          expect(items.last.isExcluded, isTrue);
        },
      );

      test('an empty snapshot has no items', () async {
        final repo = await driver.withSnapshot(const SnapshotScenario());

        final result = await repo.getSnapshot('h-1', 2026, 5);

        expect(result['items'], isEmpty);
      });

      test('a month without a snapshot is a NotFoundFailure', () async {
        final repo = await driver.withoutSnapshot();

        expect(
          repo.getSnapshot('h-1', 2026, 5),
          throwsA(isA<NotFoundFailure>()),
        );
      });

      test(
        'sync returns the snapshot id; clear, update, delete complete',
        () async {
          final repo = await driver.accepting('s-9');

          expect(await repo.syncSnapshot('h-1', 2026, 5), 's-9');
          await repo.clearSnapshot('h-1', 2026, 5);
          await repo.updateItem('i-1', 125000.5, 'Mercado', true);
          await repo.deleteItem('i-1');
        },
      );

      test(
        'every mutation on a settled period is a PeriodClosedFailure',
        () async {
          final repo = await driver.settledPeriod();

          expect(
            repo.syncSnapshot('h-1', 2026, 5),
            throwsA(isA<PeriodClosedFailure>()),
          );
          expect(
            repo.clearSnapshot('h-1', 2026, 5),
            throwsA(isA<PeriodClosedFailure>()),
          );
          expect(
            repo.updateItem('i-1', 1, 'x', false),
            throwsA(isA<PeriodClosedFailure>()),
          );
          expect(repo.deleteItem('i-1'), throwsA(isA<PeriodClosedFailure>()));
        },
      );

      test('a refused caller surfaces as an exception on every call', () async {
        final repo = await driver.forbidding();

        expect(repo.getSnapshot('h-1', 2026, 5), throwsException);
        expect(repo.syncSnapshot('h-1', 2026, 5), throwsException);
        expect(repo.deleteItem('i-1'), throwsException);
      });

      test('every operation surfaces backend failures as exceptions', () async {
        final repo = await driver.failing();

        expect(repo.getSnapshot('h-1', 2026, 5), throwsException);
        expect(repo.updateItem('i-1', 1, 'x', false), throwsException);
      });
    },
    skip: driver.skipReason,
  );
}
