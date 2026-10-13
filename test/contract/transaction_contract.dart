import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [TransactionRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class TransactionContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend lists [transactions] (personal and household).
  Future<TransactionRepository> withTransactions(
    List<Transaction> transactions,
  );

  /// A repository whose backend accepts every write (create, update, delete,
  /// pay credit card).
  Future<TransactionRepository> accepting();

  /// A repository whose backend rejects every write because the period is
  /// settled or locked.
  Future<TransactionRepository> periodClosed();

  /// A repository whose backend rejects every call with a server error.
  Future<TransactionRepository> failing();
}

Transaction _tx(
  String id, {
  double amount = 1000,
  String type = 'expense',
  DateTime? date,
}) => Transaction(
  id: id,
  accountId: 'acc-1',
  amount: amount,
  type: type,
  category: 'Comida',
  description: 'almuerzo',
  date: date ?? DateTime.utc(2026, 3, 10, 15, 30),
  context: 'personal',
  userId: 'user-1',
);

/// Behavior every [TransactionRepository] implementation must satisfy.
void runTransactionContract(TransactionContractDriver driver) {
  group('${driver.name} satisfies the TransactionRepository contract', () {
    test('getTransactions returns the stored transactions', () async {
      final repo = await driver.withTransactions([
        _tx('t-1', amount: 1500.5),
        _tx('t-2', type: 'income', amount: 90000),
      ]);

      final list = await repo.getTransactions();

      expect(list.map((t) => t.id), ['t-1', 't-2']);
      expect(list.first.amount, 1500.5);
      expect(list.first.accountId, 'acc-1');
      expect(list.first.date, DateTime.utc(2026, 3, 10, 15, 30));
      expect(list.last.type, 'income');
    });

    test('getTransactions with filters still returns the rows', () async {
      final repo = await driver.withTransactions([_tx('t-1')]);

      final list = await repo.getTransactions(
        startDate: DateTime.utc(2026, 3, 1),
        endDate: DateTime.utc(2026, 3, 31),
        budgetId: 'goal-1',
        limit: 20,
      );

      expect(list.single.id, 't-1');
    });

    test('getTransactions returns an empty list when there are none', () async {
      final repo = await driver.withTransactions(const []);

      expect(await repo.getTransactions(), isEmpty);
    });

    test('getHouseholdTransactions returns the household rows', () async {
      final repo = await driver.withTransactions([
        _tx('h-1', amount: 250),
        _tx('h-2', amount: 75.25),
      ]);

      final list = await repo.getHouseholdTransactions('hh-1');

      expect(list.map((t) => t.id), ['h-1', 'h-2']);
      expect(list.last.amount, 75.25);
    });

    test('create, update, delete and payCreditCard complete', () async {
      final repo = await driver.accepting();

      await repo.createTransaction(
        accountId: 'acc-1',
        amount: 1000,
        type: 'expense',
        category: 'Comida',
        description: 'almuerzo',
        date: DateTime.utc(2026, 3, 10),
        context: 'personal',
      );
      await repo.updateTransaction(_tx('t-1', amount: 2000));
      await repo.deleteTransaction('t-1');
      await repo.payCreditCard(
        vaultCardId: 'vc-1',
        amount: 200000,
        accountId: 'acc-1',
        date: DateTime.utc(2026, 3, 10),
      );
    });

    test('a closed period rejects every write', () async {
      final repo = await driver.periodClosed();

      expect(
        repo.createTransaction(
          accountId: 'acc-1',
          amount: 1,
          type: 'expense',
          category: 'x',
          description: '',
          date: DateTime.utc(2026, 3, 10),
          context: 'household',
          householdId: 'hh-1',
        ),
        throwsException,
      );
      expect(repo.updateTransaction(_tx('t-1')), throwsException);
      expect(repo.deleteTransaction('t-1'), throwsException);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getTransactions(), throwsException);
      expect(repo.getHouseholdTransactions('hh-1'), throwsException);
      expect(
        repo.createTransaction(
          accountId: 'acc-1',
          amount: 1,
          type: 'expense',
          category: 'x',
          description: '',
          date: DateTime.utc(2026, 3, 10),
          context: 'personal',
        ),
        throwsException,
      );
      expect(repo.updateTransaction(_tx('t-1')), throwsException);
      expect(repo.deleteTransaction('t-1'), throwsException);
      expect(
        repo.payCreditCard(
          vaultCardId: 'vc-1',
          amount: 1,
          accountId: 'acc-1',
          date: DateTime.utc(2026, 3, 10),
        ),
        throwsException,
      );
    });
  }, skip: driver.skipReason);
}
