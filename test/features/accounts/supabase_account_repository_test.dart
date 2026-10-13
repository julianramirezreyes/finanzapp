import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _accId = '22222222-2222-2222-2222-222222222222';

Map<String, dynamic> _row(String id, {int order = 1, num balance = 1500}) => {
  'id': id,
  'name': 'Cuenta $id',
  'type': 'cash',
  'balance': balance,
  'currency': 'COP',
  'include_in_net_worth': true,
  'display_order': order,
  'cutoff_day': null,
};

Future<(FakeSupabaseHttp, SupabaseAccountRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseAccountRepository(fake.client));
}

Account _account(String id, {int? cutoffDay}) => Account(
  id: id,
  name: 'Nueva $id',
  type: 'credit',
  balance: 0,
  currency: 'USD',
  includeInNetWorth: false,
  cutoffDay: cutoffDay,
);

void main() {
  group('SupabaseAccountRepository.getAccounts', () {
    test(
      'selects live accounts of the session user in display order',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.json([_row('a1'), _row('a2', order: 2)]),
        ]);

        final accounts = await repo.getAccounts();

        expect(fake.lastRequest.method, 'GET');
        expect(fake.lastRequest.path, '/rest/v1/finanzapp_accounts');
        expect(
          fake.lastRequest.query['select'],
          'id,name,type,balance,currency,include_in_net_worth,display_order,'
          'cutoff_day',
        );
        expect(fake.lastRequest.query['user_id'], 'eq.$_uid');
        expect(fake.lastRequest.query['deleted_at'], 'is.null');
        expect(
          fake.lastRequest.query['order'],
          'display_order.asc.nullslast,created_at.desc.nullslast',
        );
        expect(accounts.map((a) => a.id), ['a1', 'a2']);
        expect(accounts.first.balance, 1500);
        expect(accounts.last.displayOrder, 2);
      },
    );

    test('empty result is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(await repo.getAccounts(), isEmpty);
    });

    test('no session fails as Unauthenticated without a request', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json([]));
      final repo = SupabaseAccountRepository(fake.client);

      await expectLater(
        repo.getAccounts(),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseAccountRepository.createAccount', () {
    test('calls fz_create_account with the new account data', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row('new'))]);

      await repo.createAccount('Nueva', 'savings', 'COP', 250000.5);

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_account');
      expect(fake.lastRequest.json, {
        'p_name': 'Nueva',
        'p_type': 'savings',
        'p_currency': 'COP',
        'p_initial_balance': 250000.5,
        'p_include_in_net_worth': true,
      });
    });

    test('forwards includeInNetWorth false', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row('n'))]);

      await repo.createAccount(
        'Tarjeta',
        'credit',
        'COP',
        0,
        includeInNetWorth: false,
      );

      expect(fake.lastRequest.json['p_include_in_net_worth'], false);
    });

    test('FZ400 is a ValidationFailure with the SQL message', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'Tipo de cuenta inválido',
        ),
      ]);

      await expectLater(
        repo.createAccount('x', 'bogus', 'COP', 0),
        throwsA(
          isA<ValidationFailure>().having(
            (e) => e.message,
            'message',
            'Tipo de cuenta inválido',
          ),
        ),
      );
    });
  });

  group('SupabaseAccountRepository.updateAccount', () {
    test(
      'updates only the five granted columns of the owned account',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.json([
            {'id': _accId},
          ]),
        ]);

        await repo.updateAccount(_account(_accId, cutoffDay: 15));

        expect(fake.lastRequest.method, 'PATCH');
        expect(fake.lastRequest.path, '/rest/v1/finanzapp_accounts');
        expect(fake.lastRequest.query['id'], 'eq.$_accId');
        expect(fake.lastRequest.query['user_id'], 'eq.$_uid');
        expect(fake.lastRequest.json, {
          'name': 'Nueva $_accId',
          'type': 'credit',
          'currency': 'USD',
          'include_in_net_worth': false,
          'cutoff_day': 15,
        });
      },
    );

    test('sends a null cutoff_day to clear it', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([
          {'id': _accId},
        ]),
      ]);

      await repo.updateAccount(_account(_accId));

      expect(fake.lastRequest.json.containsKey('cutoff_day'), isTrue);
      expect(fake.lastRequest.json['cutoff_day'], isNull);
    });

    test('0 rows updated is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      await expectLater(
        repo.updateAccount(_account(_accId)),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseAccountRepository.reorderAccounts', () {
    test('sends the new order to fz_reorder_accounts', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.reorderAccounts([_account('acc-2'), _account('acc-1')]);

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_reorder_accounts');
      expect(fake.lastRequest.json, {
        'p_items': [
          {'id': 'acc-2', 'order': 0},
          {'id': 'acc-1', 'order': 1},
        ],
      });
    });

    test('server errors surface as typed failures', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(500, code: 'XX000', message: 'boom'),
      ]);

      await expectLater(
        repo.reorderAccounts([_account('a')]),
        throwsA(isA<UnknownFailure>()),
      );
    });
  });

  group('SupabaseAccountRepository.deleteAccount', () {
    test('calls fz_delete_account with the id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deleteAccount(_accId);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_account');
      expect(fake.lastRequest.json, {'p_account_id': _accId});
    });

    test('FZ404 is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(404, code: 'FZ404', message: 'Cuenta no encontrada'),
      ]);

      await expectLater(
        repo.deleteAccount(_accId),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseAccountRepository.getDebtSummary', () {
    test('calls fz_account_debt_summary and returns the map', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json({
          'total_debt': 95000,
          'month_debt': 20000,
          'cutoff_day': 0,
          'days_until_cutoff': 7,
        }),
      ]);

      final summary = await repo.getDebtSummary(_accId);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_account_debt_summary');
      expect(fake.lastRequest.json, {'p_account_id': _accId});
      expect(summary['total_debt'], 95000);
      expect(summary['month_debt'], 20000);
      expect(summary['days_until_cutoff'], 7);
    });
  });

  group('SupabaseAccountRepository.getAccountWithPockets', () {
    test('composes the account, its pockets and the total value', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(_accId, balance: 1000)]),
        FakeResponse.json([
          {
            'id': 'p1',
            'account_id': _accId,
            'name': 'Viaje',
            'balance': 250.5,
            'created_at': '2026-03-01T10:00:00',
            'updated_at': '2026-03-02T10:00:00',
          },
          {
            'id': 'p2',
            'account_id': _accId,
            'name': 'Ahorro',
            'balance': 100,
            'created_at': '2026-03-03T10:00:00',
            'updated_at': '2026-03-03T10:00:00',
          },
        ]),
      ]);

      final result = await repo.getAccountWithPockets(_accId);

      expect(fake.requests, hasLength(2));
      expect(fake.requests[0].path, '/rest/v1/finanzapp_accounts');
      expect(fake.requests[0].query['id'], 'eq.$_accId');
      expect(fake.requests[0].query['user_id'], 'eq.$_uid');
      expect(fake.requests[0].query['deleted_at'], 'is.null');
      expect(fake.requests[1].path, '/rest/v1/finanzapp_pockets');
      expect(fake.requests[1].query['account_id'], 'eq.$_accId');
      expect(fake.requests[1].query['order'], 'created_at.asc.nullslast');

      expect(result['id'], _accId);
      expect(result['balance'], 1000);
      expect(result['total_value'], 1350.5);
      expect(result['pockets'], hasLength(2));
      // Parsed by the existing domain model exactly like the Go payload.
      final parsed = AccountWithPockets.fromJson(result);
      expect(parsed.account.name, 'Cuenta $_accId');
      expect(parsed.pockets.map((p) => p.name), ['Viaje', 'Ahorro']);
      expect(parsed.totalValue, 1350.5);
    });

    test('unknown account is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      await expectLater(
        repo.getAccountWithPockets(_accId),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseAccountRepository error mapping', () {
    test(
      'expired JWT signs the user out and surfaces Unauthenticated',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.error(401, code: 'PGRST301', message: 'JWT expired'),
        ]);

        await expectLater(
          repo.getAccounts(),
          throwsA(isA<UnauthenticatedFailure>()),
        );
        expect(fake.client.auth.currentSession, isNull);
      },
    );

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(repo.getAccounts(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.createAccount('x', 'cash', 'COP', 0),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('unknown database errors never leak SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation "finanzapp_accounts" exploded',
        ),
      ]);

      await expectLater(
        repo.getAccounts(),
        throwsA(
          isA<UnknownFailure>().having(
            (e) => e.message,
            'message',
            isNot(contains('finanzapp_accounts')),
          ),
        ),
      );
    });
  });

  group('accountRepositoryProvider', () {
    test('supabase flag selects SupabaseAccountRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.accounts: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final AccountRepository repo = container.read(accountRepositoryProvider);

      expect(repo, isA<SupabaseAccountRepository>());
    });
  });
}
