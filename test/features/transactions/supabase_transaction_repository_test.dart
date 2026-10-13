import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/transactions_provider.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _txId = '44444444-4444-4444-4444-444444444444';

/// A transaction as `fz_transaction_to_json` returns it (20 Go keys).
Map<String, dynamic> _row({
  String id = _txId,
  num amount = 1500.5,
  String type = 'expense',
  String date = '2026-03-10T15:30:00+00:00',
}) => {
  'id': id,
  'account_id': 'acc-1',
  'amount': amount,
  'type': type,
  'category': 'Comida',
  'description': 'almuerzo',
  'date': date,
  'context': 'personal',
  'household_id': null,
  'period_id': null,
  'budget_id': null,
  'destination_account_id': null,
  'pocket_id': null,
  'exclude_from_balance': false,
  'paid_with_credit_card': false,
  'credit_card_account_id': null,
  'vault_card_id': null,
  'installments': 1,
  'is_internal_transfer': false,
  'created_at': '2026-03-10T15:31:00.123456+00:00',
};

Future<(FakeSupabaseHttp, SupabaseTransactionRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseTransactionRepository(fake.client));
}

Transaction _localDated({String id = _txId}) => Transaction(
  id: id,
  accountId: 'acc-1',
  amount: 1000,
  type: 'expense',
  category: 'food',
  description: 'lunch',
  // LOCAL (naive) date: toJson must serialize it as UTC with a Z offset.
  date: DateTime(2026, 1, 15, 10, 30),
  context: 'personal',
  userId: _uid,
);

void main() {
  group('SupabaseTransactionRepository.getTransactions', () {
    test('defaults to fz_list_transactions with only the limit', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(), _row(id: 'tx-2', type: 'income')]),
      ]);

      final list = await repo.getTransactions();

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_transactions');
      expect(fake.lastRequest.json, {'p_limit': 50});
      expect(list.map((t) => t.id), [_txId, 'tx-2']);
      expect(list.first.amount, 1500.5);
      expect(list.first.date, DateTime.utc(2026, 3, 10, 15, 30));
      expect(list.first.installments, 1);
      expect(list.last.type, 'income');
    });

    test('sends date range, budget and limit as named parameters', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json([])]);

      await repo.getTransactions(
        startDate: DateTime.utc(2026, 3, 1),
        endDate: DateTime.utc(2026, 3, 31, 23, 59),
        budgetId: 'goal-42',
        limit: 200,
      );

      expect(fake.lastRequest.json, {
        'p_start': '2026-03-01T00:00:00.000Z',
        'p_end': '2026-03-31T23:59:00.000Z',
        'p_budget_id': 'goal-42',
        'p_limit': 200,
      });
    });

    test('serializes local dates as UTC', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json([])]);

      await repo.getTransactions(startDate: DateTime(2026, 3, 1, 8));

      final sent = fake.lastRequest.json['p_start'] as String;
      expect(sent.endsWith('Z'), isTrue);
      expect(DateTime.parse(sent), DateTime(2026, 3, 1, 8).toUtc());
    });

    test('omits budget and range when not given', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json([])]);

      await repo.getTransactions(limit: 10);

      expect(fake.lastRequest.json.containsKey('p_budget_id'), isFalse);
      expect(fake.lastRequest.json.containsKey('p_start'), isFalse);
      expect(fake.lastRequest.json.containsKey('p_end'), isFalse);
      expect(fake.lastRequest.json['p_limit'], 10);
    });

    test('an empty result is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(await repo.getTransactions(), isEmpty);
    });

    test('budgetTransactionsProvider asks for the budget history', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json([])]);
      final container = ProviderContainer(
        overrides: [transactionRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await container.read(budgetTransactionsProvider('goal-99').future);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_transactions');
      expect(fake.lastRequest.json, {'p_budget_id': 'goal-99', 'p_limit': 200});
    });
  });

  group('SupabaseTransactionRepository.getHouseholdTransactions', () {
    test('calls fz_list_household_transactions', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row()]),
      ]);

      final list = await repo.getHouseholdTransactions('hh-1');

      expect(
        fake.lastRequest.path,
        '/rest/v1/rpc/fz_list_household_transactions',
      );
      expect(fake.lastRequest.json, {'p_household_id': 'hh-1'});
      expect(list.single.id, _txId);
    });

    test('a non-member gets a ForbiddenFailure (FZ403)', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'No tienes acceso a este hogar',
        ),
      ]);

      await expectLater(
        repo.getHouseholdTransactions('hh-1'),
        throwsA(
          isA<ForbiddenFailure>().having(
            (f) => f.message,
            'message',
            'No tienes acceso a este hogar',
          ),
        ),
      );
    });
  });

  group('SupabaseTransactionRepository.createTransaction', () {
    test('sends the Http payload to fz_create_transaction', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createTransaction(
        accountId: 'acc-1',
        amount: 1000,
        type: 'expense',
        category: 'food',
        description: 'lunch',
        date: DateTime(2026, 1, 15, 10, 30),
        context: 'personal',
      );

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_transaction');
      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect(p['account_id'], 'acc-1');
      expect(p['amount'], 1000);
      expect(p['type'], 'expense');
      expect(p['category'], 'food');
      expect(p['description'], 'lunch');
      expect(p['context'], 'personal');
      expect(p['exclude_from_balance'], false);
      expect(p['paid_with_credit_card'], false);
      expect(p['installments'], 1);
      expect((p['date'] as String).endsWith('Z'), isTrue);
      for (final key in [
        'household_id',
        'budget_id',
        'destination_account_id',
        'pocket_id',
        'credit_card_account_id',
        'vault_card_id',
        'user_id',
      ]) {
        expect(p.containsKey(key), isFalse, reason: key);
      }
    });

    test('forwards every optional reference', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createTransaction(
        accountId: 'acc-1',
        amount: 250.75,
        type: 'transfer',
        category: 'Transferencia',
        description: '',
        date: DateTime.utc(2026, 3, 10),
        context: 'household',
        householdId: 'hh-1',
        budgetId: 'b-1',
        destinationAccountId: 'acc-2',
        pocketId: 'pk-1',
        excludeFromBalance: true,
        paidWithCreditCard: true,
        creditCardAccountId: 'cc-legacy',
        vaultCardId: 'vc-1',
        installments: 6,
      );

      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect(p['household_id'], 'hh-1');
      expect(p['budget_id'], 'b-1');
      expect(p['destination_account_id'], 'acc-2');
      expect(p['pocket_id'], 'pk-1');
      expect(p['exclude_from_balance'], true);
      expect(p['paid_with_credit_card'], true);
      expect(p['credit_card_account_id'], 'cc-legacy');
      expect(p['vault_card_id'], 'vc-1');
      expect(p['installments'], 6);
      expect(p['amount'], 250.75);
      expect(p['date'], '2026-03-10T00:00:00.000Z');
    });

    test('FZ423 (closed period) is a PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está liquidado o bloqueado',
        ),
      ]);

      await expectLater(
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
        throwsA(
          isA<PeriodClosedFailure>().having(
            (f) => f.message,
            'message',
            'El periodo está liquidado o bloqueado',
          ),
        ),
      );
    });

    test('FZ400 is a ValidationFailure with the SQL message', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El monto debe ser mayor a cero',
        ),
      ]);

      await expectLater(
        repo.createTransaction(
          accountId: 'acc-1',
          amount: 0,
          type: 'expense',
          category: 'x',
          description: '',
          date: DateTime.utc(2026, 3, 10),
          context: 'personal',
        ),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.toString(),
            'toString',
            'El monto debe ser mayor a cero',
          ),
        ),
      );
    });

    test('FZ404 (foreign account) is a NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(404, code: 'FZ404', message: 'Cuenta no encontrada'),
      ]);

      await expectLater(
        repo.createTransaction(
          accountId: 'acc-x',
          amount: 1,
          type: 'expense',
          category: 'x',
          description: '',
          date: DateTime.utc(2026, 3, 10),
          context: 'personal',
        ),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test('FZ403 (foreign budget) is a ForbiddenFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'El presupuesto no pertenece al usuario',
        ),
      ]);

      await expectLater(
        repo.createTransaction(
          accountId: 'acc-1',
          amount: 1,
          type: 'expense',
          category: 'x',
          description: '',
          date: DateTime.utc(2026, 3, 10),
          context: 'personal',
          budgetId: 'b-x',
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
    });
  });

  group('SupabaseTransactionRepository.updateTransaction', () {
    test('calls fz_update_transaction with id apart and a UTC date', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.updateTransaction(_localDated(id: 'tx-42'));

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_transaction');
      expect(fake.lastRequest.json['p_id'], 'tx-42');
      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect((p['date'] as String).endsWith('Z'), isTrue);
      expect(p['amount'], 1000);
      expect(p['account_id'], 'acc-1');
      expect(p['installments'], 1);
      // Identity comes from the session, never from the payload.
      expect(p.containsKey('id'), isFalse);
      expect(p.containsKey('user_id'), isFalse);
    });

    test('FZ423 on edit is a PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está liquidado o bloqueado',
        ),
      ]);

      await expectLater(
        repo.updateTransaction(_localDated()),
        throwsA(isA<PeriodClosedFailure>()),
      );
    });

    test('FZ404 on edit is a NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Transacción no encontrada',
        ),
      ]);

      await expectLater(
        repo.updateTransaction(_localDated()),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseTransactionRepository.deleteTransaction', () {
    test('calls fz_delete_transaction with the id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deleteTransaction('tx-9');

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_transaction');
      expect(fake.lastRequest.json, {'p_id': 'tx-9'});
    });

    test('FZ423 on delete is a PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está liquidado o bloqueado',
        ),
      ]);

      await expectLater(
        repo.deleteTransaction('tx-9'),
        throwsA(isA<PeriodClosedFailure>()),
      );
    });

    test('FZ404 on delete is a NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Transacción no encontrada',
        ),
      ]);

      await expectLater(
        repo.deleteTransaction('tx-9'),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseTransactionRepository.payCreditCard', () {
    test('sends vault_card_id (not credit_card_account_id)', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.payCreditCard(
        vaultCardId: 'vault-card-123',
        amount: 30000,
        accountId: 'paying-account-9',
        date: DateTime.utc(2026, 1, 15),
        description: 'Pago de prueba',
      );

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_pay_credit_card');
      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect(p, {
        'vault_card_id': 'vault-card-123',
        'amount': 30000,
        'account_id': 'paying-account-9',
        'date': '2026-01-15T00:00:00.000Z',
        'description': 'Pago de prueba',
      });
    });

    test('defaults the description when none is given', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.payCreditCard(
        vaultCardId: 'vault-card-1',
        amount: 10000,
        accountId: 'acc-1',
        date: DateTime.utc(2026, 2, 1),
      );

      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect(p['description'], 'Pago Tarjeta de Crédito');
    });

    test('FZ403 (foreign card) is a ForbiddenFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'La cuenta o la tarjeta no pertenece al usuario',
        ),
      ]);

      await expectLater(
        repo.payCreditCard(
          vaultCardId: 'vc',
          amount: 1,
          accountId: 'acc-1',
          date: DateTime.utc(2026, 2, 1),
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('FZ400 (amount over the limit) is a ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El monto excede el máximo permitido',
        ),
      ]);

      await expectLater(
        repo.payCreditCard(
          vaultCardId: 'vc',
          amount: 99999999,
          accountId: 'acc-1',
          date: DateTime.utc(2026, 2, 1),
        ),
        throwsA(isA<ValidationFailure>()),
      );
    });
  });

  group('SupabaseTransactionRepository error mapping', () {
    test(
      'expired JWT signs the user out and surfaces Unauthenticated',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.error(401, code: 'PGRST301', message: 'JWT expired'),
        ]);

        await expectLater(
          repo.getTransactions(),
          throwsA(isA<UnauthenticatedFailure>()),
        );
        expect(fake.client.auth.currentSession, isNull);
      },
    );

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(repo.getTransactions(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.deleteTransaction('tx-1'),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unexpected database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation "finanzapp_transactions" exploded',
        ),
      ]);

      await expectLater(
        repo.getTransactions(),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_transactions')),
          ),
        ),
      );
    });
  });

  group('transactionRepositoryProvider (supabase flag)', () {
    test('selects SupabaseTransactionRepository', () async {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.transactions: 'supabase'},
            ),
          ),
          supabaseClientProvider.overrideWithValue(fake.client),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(transactionRepositoryProvider),
        isA<SupabaseTransactionRepository>(),
      );
    });
  });
}
