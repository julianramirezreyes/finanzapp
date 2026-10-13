import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_harness.dart';

/// Live checks of the automation (recurring payments) slice against the LOCAL
/// stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`, through
/// 042) and `--dart-define-from-file=env/local.json`. Every fixture is created
/// through the repositories themselves (no privileged SQL). Never part of
/// default `flutter test`.
void main() {
  /// The America/Bogota calendar day (UTC-5, no DST) as a UTC midnight, which
  /// is how the app sends payment dates.
  DateTime bogotaToday() {
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 5));
    return DateTime.utc(now.year, now.month, now.day);
  }

  Future<Account> newAccount(
    SupabaseAccountRepository accounts,
    String name, {
    double balance = 1000000,
  }) async {
    await accounts.createAccount(name, 'cash', 'COP', balance);
    return (await accounts.getAccounts()).singleWhere((a) => a.name == name);
  }

  RecurringPayment draft(
    String accountId, {
    required DateTime start,
    double amount = 50000,
    String frequency = 'monthly',
    String description = 'internet',
    bool isActive = true,
  }) => RecurringPayment(
    id: '',
    accountId: accountId,
    context: 'personal',
    category: 'Servicios',
    description: description,
    amount: amount,
    frequency: frequency,
    startDate: start,
    nextExecutionDate: start,
    isAutoConfirm: false,
    isActive: isActive,
  );

  DateTime daysAgo(int days) => bogotaToday().subtract(Duration(days: days));

  DateTime daysAhead(int days) => bogotaToday().add(Duration(days: days));

  Future<Object?> failure(Future<dynamic> call) async {
    try {
      await call;
    } catch (e) {
      return e is DataFailure ? e : mapPostgrestError(e);
    }
    return null;
  }

  Future<double> balanceOf(
    SupabaseAccountRepository accounts,
    String id,
  ) async =>
      (await accounts.getAccounts()).singleWhere((a) => a.id == id).balance;

  group('Supabase automation against the local stack', () {
    test('create, list, update and delete a payment', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      final start = daysAhead(10);

      final created = await repo.createPayment(draft(acc.id, start: start));

      expect(created.id, isNotEmpty);
      expect(created.accountId, acc.id);
      expect(created.amount, 50000);
      expect(created.frequency, 'monthly');
      expect(created.isActive, isTrue, reason: 'create forces active');
      expect(created.startDate, start);
      expect(created.nextExecutionDate, start, reason: 'next starts at start');

      var all = await repo.getAllPayments();
      expect(all.map((p) => p.id), [created.id]);
      expect(all.single.description, 'internet');
      expect(all.single.startDate, start);
      expect(all.single.nextExecutionDate, start);
      expect(all.single.startDate.isUtc, isTrue);

      final newNext = daysAhead(20);
      final updated = await repo.updatePayment(
        RecurringPayment(
          id: created.id,
          accountId: acc.id,
          context: 'personal',
          category: 'Servicios',
          description: 'internet + tv',
          amount: 75000.5,
          frequency: 'weekly',
          startDate: start,
          nextExecutionDate: newNext,
          isAutoConfirm: true,
          isActive: true,
        ),
      );
      expect(updated.amount, 75000.5);
      expect(updated.frequency, 'weekly');

      all = await repo.getAllPayments();
      expect(all.single.description, 'internet + tv');
      expect(all.single.amount, 75000.5);
      expect(all.single.nextExecutionDate, newNext);
      expect(all.single.isAutoConfirm, isTrue);

      await repo.deletePayment(created.id);
      expect(await repo.getAllPayments(), isEmpty);
      expect(
        await failure(repo.deletePayment(created.id)),
        isA<ForbiddenFailure>(),
        reason: 'deleting a missing id is FZ403 (accepted delta)',
      );
    });

    test('all payments come ordered by next execution date', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      await repo.createPayment(
        draft(acc.id, start: daysAhead(30), description: 'tercero'),
      );
      await repo.createPayment(
        draft(acc.id, start: daysAhead(5), description: 'primero'),
      );
      await repo.createPayment(
        draft(acc.id, start: daysAhead(15), description: 'segundo'),
      );

      final all = await repo.getAllPayments();

      expect(all.map((p) => p.description), ['primero', 'segundo', 'tercero']);
    });

    test(
      'pending lists only active payments that are due, oldest first',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final repo = SupabaseAutomationRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');
        await repo.createPayment(
          draft(acc.id, start: daysAgo(1), description: 'ayer'),
        );
        await repo.createPayment(
          draft(acc.id, start: daysAgo(5), description: 'hace cinco'),
        );
        await repo.createPayment(
          draft(acc.id, start: bogotaToday(), description: 'hoy'),
        );
        await repo.createPayment(
          draft(acc.id, start: daysAhead(1), description: 'mañana'),
        );
        final inactive = await repo.createPayment(
          draft(acc.id, start: daysAgo(3), description: 'inactivo'),
        );
        await repo.updatePayment(
          RecurringPayment(
            id: inactive.id,
            accountId: acc.id,
            context: 'personal',
            category: 'Servicios',
            description: 'inactivo',
            amount: 50000,
            frequency: 'monthly',
            startDate: daysAgo(3),
            nextExecutionDate: daysAgo(3),
            isAutoConfirm: false,
            isActive: false,
          ),
        );

        final pending = await repo.getPendingPayments();

        expect(pending.map((p) => p.description), [
          'hace cinco',
          'ayer',
          'hoy',
        ]);
        expect((await repo.getAllPayments()), hasLength(5));
      },
    );

    test('executing a due payment creates exactly one transaction, debits the '
        'account once and advances the next date', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja', balance: 1000000);
      final due = daysAgo(3);
      final created = await repo.createPayment(
        draft(acc.id, start: due, amount: 123456.78),
      );
      expect(await balanceOf(accounts, acc.id), 1000000);
      final before = (await txs.getTransactions()).length;

      await repo.executePayment(created.id);

      final after = await txs.getTransactions();
      expect(after.length, before + 1, reason: 'exactly one transaction');
      final tx = after.singleWhere((t) => t.description == 'internet');
      expect(tx.type, 'expense');
      expect(tx.amount, 123456.78);
      expect(tx.accountId, acc.id);
      expect(tx.category, 'Servicios');
      expect(
        await balanceOf(accounts, acc.id),
        closeTo(1000000 - 123456.78, 0.001),
        reason: 'debited once',
      );
      // Accepted parity quirk: dated midnight UTC of the due date.
      expect(tx.date.toUtc(), due);

      final stored = (await repo.getAllPayments()).single;
      final expectedNext = DateTime.utc(due.year, due.month + 1, due.day);
      expect(stored.nextExecutionDate, expectedNext);
      expect(stored.startDate, due, reason: 'start date does not move');
      expect(await repo.getPendingPayments(), isEmpty);
    });

    test('a weekly payment advances by seven days', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      final due = daysAgo(2);
      final created = await repo.createPayment(
        draft(acc.id, start: due, frequency: 'weekly'),
      );

      await repo.executePayment(created.id);

      expect(
        (await repo.getAllPayments()).single.nextExecutionDate,
        due.add(const Duration(days: 7)),
      );
    });

    test(
      'a payment that is not due is refused and nothing is written',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final repo = SupabaseAutomationRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');
        final start = daysAhead(5);
        final created = await repo.createPayment(draft(acc.id, start: start));
        final before = (await txs.getTransactions()).length;

        final failed = await failure(repo.executePayment(created.id));

        expect(failed, isA<ConflictFailure>());
        expect((failed! as ConflictFailure).message, contains('aún no vence'));
        expect((await txs.getTransactions()).length, before);
        expect(await balanceOf(accounts, acc.id), 1000000);
        expect((await repo.getAllPayments()).single.nextExecutionDate, start);
      },
    );

    test('an inactive payment is refused with a conflict', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      final due = daysAgo(2);
      final created = await repo.createPayment(draft(acc.id, start: due));
      await repo.updatePayment(
        RecurringPayment(
          id: created.id,
          accountId: acc.id,
          context: 'personal',
          category: 'Servicios',
          description: 'internet',
          amount: 50000,
          frequency: 'monthly',
          startDate: due,
          nextExecutionDate: due,
          isAutoConfirm: false,
          isActive: false,
        ),
      );

      expect(
        await failure(repo.executePayment(created.id)),
        isA<ConflictFailure>(),
      );
      expect(await balanceOf(accounts, acc.id), 1000000);
    });

    test('executing twice is refused: one transaction, debited once', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final repo = SupabaseAutomationRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      final created = await repo.createPayment(
        draft(acc.id, start: daysAgo(1), amount: 40000),
      );
      final before = (await txs.getTransactions()).length;

      await repo.executePayment(created.id);
      final second = await failure(repo.executePayment(created.id));

      expect(second, isA<ConflictFailure>());
      expect((await txs.getTransactions()).length, before + 1);
      expect(await balanceOf(accounts, acc.id), 960000);
    });

    test(
      'invalid payloads are validation failures; nothing is stored',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final repo = SupabaseAutomationRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');

        expect(
          await failure(
            repo.createPayment(draft(acc.id, start: daysAhead(1), amount: 0)),
          ),
          isA<ValidationFailure>(),
        );
        expect(
          await failure(
            repo.createPayment(
              draft(acc.id, start: daysAhead(1), frequency: 'daily'),
            ),
          ),
          isA<ValidationFailure>(),
        );
        expect(await repo.getAllPayments(), isEmpty);
      },
    );

    test(
      'two users: no read, no write, no execute of the foreign payment',
      () async {
        final (a, b) = await LiveHarness.twoUsers();
        final accountsA = SupabaseAccountRepository(a.client);
        final accountsB = SupabaseAccountRepository(b.client);
        final txsB = SupabaseTransactionRepository(b.client);
        final repoA = SupabaseAutomationRepository(a.client);
        final repoB = SupabaseAutomationRepository(b.client);
        final accA = await newAccount(accountsA, 'A caja');
        final accB = await newAccount(accountsB, 'B caja');
        final start = daysAgo(2);
        final payA = await repoA.createPayment(
          draft(accA.id, start: start, description: 'de A'),
        );

        // Reads never leak the foreign payment.
        expect(await repoB.getAllPayments(), isEmpty);
        expect(await repoB.getPendingPayments(), isEmpty);
        expect((await repoA.getPendingPayments()).map((p) => p.id), [payA.id]);

        // Writes by id are FZ403 and change nothing.
        final foreignUpdate = RecurringPayment(
          id: payA.id,
          accountId: accB.id,
          context: 'personal',
          category: 'hack',
          description: 'hack',
          amount: 1,
          frequency: 'monthly',
          startDate: start,
          nextExecutionDate: start,
          isAutoConfirm: false,
          isActive: true,
        );
        expect(
          await failure(repoB.updatePayment(foreignUpdate)),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(repoB.deletePayment(payA.id)),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(repoB.executePayment(payA.id)),
          isA<ForbiddenFailure>(),
        );

        // IDOR on create: pointing a payment at someone else's account.
        expect(
          await failure(repoB.createPayment(draft(accA.id, start: start))),
          isA<NotFoundFailure>(),
        );

        final intact = (await repoA.getAllPayments()).single;
        expect(intact.id, payA.id);
        expect(intact.description, 'de A');
        expect(intact.amount, 50000);
        expect(intact.nextExecutionDate, start);
        expect(await balanceOf(accountsA, accA.id), 1000000);
        expect(await balanceOf(accountsB, accB.id), 1000000);
        expect(
          (await txsB.getTransactions()).where((t) => t.description == 'de A'),
          isEmpty,
        );
      },
    );

    test('anon cannot read the table or call the automation rpcs', () async {
      final anon = LiveHarness.anonClient();
      const zero = '00000000-0000-0000-0000-000000000000';

      expect(
        await failure(anon.from('finanzapp_recurring_payments').select('id')),
        isA<ForbiddenFailure>(),
      );
      for (final (name, params) in <(String, Map<String, dynamic>?)>[
        ('fz_pending_recurring_payments', null),
        ('fz_execute_recurring_payment', {'p_id': zero}),
        ('fz_delete_recurring_payment', {'p_id': zero}),
        ('fz_create_recurring_payment', {'p': <String, dynamic>{}}),
        (
          'fz_update_recurring_payment',
          {'p_id': zero, 'p': <String, dynamic>{}},
        ),
      ]) {
        expect(
          await failure(anon.rpc<dynamic>(name, params: params)),
          isA<ForbiddenFailure>(),
          reason: name,
        );
      }
    });
  }, skip: LiveHarness.skipReason);
}
