import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/data/supabase_automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _accId = '22222222-2222-2222-2222-222222222222';
const _payId = '33333333-3333-3333-3333-333333333333';

/// A payment as the RPCs answer it (Go JSON shape: RFC 3339 midnight UTC).
Map<String, dynamic> _rpcRow({String id = _payId}) => {
  'id': id,
  'user_id': _uid,
  'account_id': _accId,
  'context': 'personal',
  'household_id': null,
  'budget_id': null,
  'category': 'utilities',
  'description': 'internet',
  'amount': 50000,
  'frequency': 'monthly',
  'start_date': '2026-01-01T00:00:00Z',
  'next_date': '2026-02-01T00:00:00Z',
  'last_executed_at': null,
  'is_auto_confirm': true,
  'is_active': true,
  'created_at': '2026-01-01T10:00:00+00:00',
};

/// A payment as the table select answers it (dates are plain `YYYY-MM-DD`).
Map<String, dynamic> _tableRow({String id = _payId}) => {
  'id': id,
  'account_id': _accId,
  'context': 'personal',
  'household_id': null,
  'budget_id': null,
  'category': 'utilities',
  'description': null,
  'amount': 50000.5,
  'frequency': 'weekly',
  'start_date': '2026-01-01',
  'next_date': '2026-02-01',
  'is_auto_confirm': null,
  'is_active': true,
};

/// LOCAL (naive) dates so the test proves `toJson()` serializes UTC.
RecurringPayment _localDatedPayment({String id = _payId}) => RecurringPayment(
  id: id,
  accountId: _accId,
  context: 'personal',
  category: 'utilities',
  description: 'internet',
  amount: 50000,
  frequency: 'monthly',
  startDate: DateTime(2026, 1, 1, 8, 0),
  nextExecutionDate: DateTime(2026, 2, 1, 8, 0),
  isAutoConfirm: true,
  isActive: true,
);

Future<(FakeSupabaseHttp, SupabaseAutomationRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseAutomationRepository(fake.client));
}

void main() {
  group('SupabaseAutomationRepository reads', () {
    test('getPendingPayments calls fz_pending_recurring_payments', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_rpcRow(), _rpcRow(id: 'rp-2')]),
      ]);

      final pending = await repo.getPendingPayments();

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(
        fake.lastRequest.path,
        '/rest/v1/rpc/fz_pending_recurring_payments',
      );
      expect(pending.map((p) => p.id), [_payId, 'rp-2']);
      expect(pending.first.nextExecutionDate, DateTime.utc(2026, 2, 1));
      expect(pending.first.amount, 50000);
    });

    test('getPendingPayments treats null as an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(null)]);

      expect(await repo.getPendingPayments(), isEmpty);
    });

    test('getAllPayments selects explicit granted columns for the owner, '
        'ordered by next execution date', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_tableRow()]),
      ]);

      final all = await repo.getAllPayments();

      expect(fake.lastRequest.method, 'GET');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_recurring_payments');
      expect(
        fake.lastRequest.query['select'],
        'id,account_id,context,household_id,budget_id,category,description,'
        'amount,frequency,start_date,next_date:next_execution_date,'
        'is_auto_confirm,is_active',
      );
      expect(fake.lastRequest.query['user_id'], 'eq.$_uid');
      expect(
        fake.lastRequest.query['order'],
        'next_execution_date.asc.nullslast',
      );
      expect(all, hasLength(1));
    });

    test(
      'getAllPayments normalizes plain dates to UTC and null columns',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json([_tableRow()]),
        ]);

        final payment = (await repo.getAllPayments()).single;

        expect(payment.startDate, DateTime.utc(2026, 1, 1));
        expect(payment.startDate.isUtc, isTrue);
        expect(payment.nextExecutionDate, DateTime.utc(2026, 2, 1));
        expect(payment.description, '');
        expect(payment.isAutoConfirm, isFalse);
        expect(payment.amount, 50000.5);
        expect(payment.frequency, 'weekly');
      },
    );

    test('getAllPayments without a session is Unauthenticated', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseAutomationRepository(fake.client);

      await expectLater(
        repo.getAllPayments(),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseAutomationRepository writes', () {
    test('createPayment serializes start_date and next_date with Z', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_rpcRow())]);

      final created = await repo.createPayment(_localDatedPayment());

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_recurring_payment');
      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect((p['start_date'] as String).endsWith('Z'), isTrue);
      expect((p['next_date'] as String).endsWith('Z'), isTrue);
      expect(p['account_id'], _accId);
      expect(p['amount'], 50000);
      expect(p['frequency'], 'monthly');
      expect(p['is_active'], isTrue);
      expect(fake.lastRequest.json.keys, ['p']);
      expect(created.id, _payId);
      expect(created.nextExecutionDate, DateTime.utc(2026, 2, 1));
    });

    test(
      'updatePayment sends the id and serializes next_date with Z',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(_rpcRow())]);

        await repo.updatePayment(_localDatedPayment(id: 'rp-9'));

        expect(fake.lastRequest.method, 'POST');
        expect(
          fake.lastRequest.path,
          '/rest/v1/rpc/fz_update_recurring_payment',
        );
        expect(fake.lastRequest.json['p_id'], 'rp-9');
        final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
        expect((p['next_date'] as String).endsWith('Z'), isTrue);
        expect((p['start_date'] as String).endsWith('Z'), isTrue);
      },
    );

    test('deletePayment calls fz_delete_recurring_payment', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deletePayment(_payId);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_recurring_payment');
      expect(fake.lastRequest.json, {'p_id': _payId});
    });

    test('executePayment calls fz_execute_recurring_payment and ignores '
        'the returned transaction id', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json('44444444-4444-4444-4444-444444444444'),
      ]);

      await repo.executePayment(_payId);

      expect(fake.requests, hasLength(1));
      expect(
        fake.lastRequest.path,
        '/rest/v1/rpc/fz_execute_recurring_payment',
      );
      expect(fake.lastRequest.json, {'p_id': _payId});
    });
  });

  group('SupabaseAutomationRepository failures', () {
    test(
      'FZ409 (not due) on execute is ConflictFailure with the message',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            409,
            code: 'FZ409',
            message: 'El pago aún no vence. Próxima ejecución: 2026-07-01',
          ),
        ]);

        await expectLater(
          repo.executePayment(_payId),
          throwsA(
            isA<ConflictFailure>().having(
              (f) => f.message,
              'message',
              'El pago aún no vence. Próxima ejecución: 2026-07-01',
            ),
          ),
        );
      },
    );

    test('FZ409 (inactive) on execute is ConflictFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          409,
          code: 'FZ409',
          message: 'El pago recurrente está inactivo',
        ),
      ]);

      await expectLater(
        repo.executePayment(_payId),
        throwsA(isA<ConflictFailure>()),
      );
    });

    test(
      'FZ403 (foreign or missing) is ForbiddenFailure on every write',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            403,
            code: 'FZ403',
            message: 'Pago recurrente no encontrado o sin acceso',
          ),
        ]);

        await expectLater(
          repo.executePayment(_payId),
          throwsA(isA<ForbiddenFailure>()),
        );
        await expectLater(
          repo.updatePayment(_localDatedPayment()),
          throwsA(isA<ForbiddenFailure>()),
        );
        await expectLater(
          repo.deletePayment(_payId),
          throwsA(isA<ForbiddenFailure>()),
        );
      },
    );

    test('FZ423 (household period settled) is PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está liquidado',
        ),
      ]);

      await expectLater(
        repo.executePayment(_payId),
        throwsA(isA<PeriodClosedFailure>()),
      );
    });

    test('FZ400 (validation) is ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El monto debe ser mayor a cero',
        ),
      ]);

      await expectLater(
        repo.createPayment(_localDatedPayment()),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.message,
            'message',
            'El monto debe ser mayor a cero',
          ),
        ),
      );
    });

    test('FZ404 (foreign account) is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(404, code: 'FZ404', message: 'Cuenta no encontrada'),
      ]);

      await expectLater(
        repo.createPayment(_localDatedPayment()),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(
        repo.getPendingPayments(),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.executePayment(_payId),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.deletePayment(_payId),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_recurring_payments exploded',
        ),
      ]);

      await expectLater(
        repo.getPendingPayments(),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_recurring_payments')),
          ),
        ),
      );
    });
  });

  group('automationRepositoryProvider', () {
    test('supabase flag selects SupabaseAutomationRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.automation: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final AutomationRepository repo = container.read(
        automationRepositoryProvider,
      );

      expect(repo, isA<SupabaseAutomationRepository>());
    });
  });
}
