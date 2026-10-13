import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _accId = '22222222-2222-2222-2222-222222222222';
const _pocketId = '33333333-3333-3333-3333-333333333333';

/// A pocket as PostgREST returns it from the table (timestamps without offset).
Map<String, dynamic> _row({
  String id = _pocketId,
  num balance = 500,
  String createdAt = '2026-03-01T10:00:00',
}) => {
  'id': id,
  'account_id': _accId,
  'name': 'Viaje',
  'balance': balance,
  'created_at': createdAt,
  'updated_at': '2026-03-02T11:30:00.123456',
};

Future<(FakeSupabaseHttp, SupabasePocketRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabasePocketRepository(fake.client));
}

void main() {
  group('SupabasePocketRepository.getPockets', () {
    test('selects the pockets of the account through the owner join', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(), _row(id: 'p2', balance: 0)]),
      ]);

      final pockets = await repo.getPockets(_accId);

      expect(fake.lastRequest.method, 'GET');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_pockets');
      expect(
        fake.lastRequest.query['select'],
        'id,account_id,name,balance,created_at,updated_at,'
        'finanzapp_accounts!inner(user_id)',
      );
      expect(fake.lastRequest.query['account_id'], 'eq.$_accId');
      expect(fake.lastRequest.query['finanzapp_accounts.user_id'], 'eq.$_uid');
      expect(fake.lastRequest.query['order'], 'name.asc.nullslast');
      expect(pockets.map((p) => p.id), [_pocketId, 'p2']);
      expect(pockets.first.balance, 500);
      expect(pockets.first.accountId, _accId);
    });

    test('table timestamps without offset are read as UTC', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json([_row()]),
      ]);

      final pocket = (await repo.getPockets(_accId)).single;

      expect(pocket.createdAt, DateTime.utc(2026, 3, 1, 10));
      expect(pocket.createdAt!.isUtc, isTrue);
      expect(pocket.updatedAt, DateTime.utc(2026, 3, 2, 11, 30, 0, 123, 456));
    });

    test('timestamps that already carry an offset are kept', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json([_row(createdAt: '2026-03-01T10:00:00+00:00')]),
      ]);

      expect(
        (await repo.getPockets(_accId)).single.createdAt,
        DateTime.utc(2026, 3, 1, 10),
      );
    });
  });

  group('SupabasePocketRepository.createPocket', () {
    test(
      'calls fz_create_pocket; the account is not debited by the client',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

        final pocket = await repo.createPocket(_accId, 'Viaje', 500);

        expect(fake.requests, hasLength(1));
        expect(fake.lastRequest.method, 'POST');
        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_pocket');
        expect(fake.lastRequest.json, {
          'p_account_id': _accId,
          'p_name': 'Viaje',
          'p_initial_balance': 500,
        });
        expect(pocket.id, _pocketId);
        expect(pocket.balance, 500);
      },
    );

    test('FZ404 for a foreign account is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(404, code: 'FZ404', message: 'Cuenta no encontrada'),
      ]);

      await expectLater(
        repo.createPocket(_accId, 'x', 0),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabasePocketRepository.deposit / withdraw', () {
    test(
      'deposit calls fz_pocket_deposit and ignores the account id',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.json(_row(balance: 700)),
        ]);

        final pocket = await repo.deposit(_accId, _pocketId, 200.25);

        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_pocket_deposit');
        expect(fake.lastRequest.json, {
          'p_pocket_id': _pocketId,
          'p_amount': 200.25,
        });
        expect(pocket.balance, 700);
      },
    );

    test('withdraw calls fz_pocket_withdraw', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json(_row(balance: 300)),
      ]);

      final pocket = await repo.withdraw(_accId, _pocketId, 200);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_pocket_withdraw');
      expect(fake.lastRequest.json, {
        'p_pocket_id': _pocketId,
        'p_amount': 200,
      });
      expect(pocket.balance, 300);
    });

    test(
      'insufficient funds (FZ400) is a ValidationFailure with the message',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            400,
            code: 'FZ400',
            message: 'Fondos insuficientes en el bolsillo',
          ),
        ]);

        await expectLater(
          repo.withdraw(_accId, _pocketId, 999),
          throwsA(
            isA<ValidationFailure>().having(
              (e) => e.message,
              'message',
              'Fondos insuficientes en el bolsillo',
            ),
          ),
        );
      },
    );

    test('FZ401 without refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.deposit(_accId, _pocketId, 1),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });
  });

  group('SupabasePocketRepository.deletePocket', () {
    test('calls fz_delete_pocket with the pocket id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deletePocket(_accId, _pocketId);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_pocket');
      expect(fake.lastRequest.json, {'p_pocket_id': _pocketId});
    });

    test('FZ404 is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Bolsillo no encontrado',
        ),
      ]);

      await expectLater(
        repo.deletePocket(_accId, _pocketId),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabasePocketRepository.updatePocket', () {
    test('renames with a direct UPDATE of name only', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row()]),
      ]);

      final pocket = await repo.updatePocket(_accId, _pocketId, 'Casa');

      expect(fake.lastRequest.method, 'PATCH');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_pockets');
      expect(fake.lastRequest.query['id'], 'eq.$_pocketId');
      expect(fake.lastRequest.query['account_id'], 'eq.$_accId');
      expect(fake.lastRequest.json, {'name': 'Casa'});
      expect(pocket.id, _pocketId);
    });

    test('0 rows updated is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      await expectLater(
        repo.updatePocket(_accId, _pocketId, 'Casa'),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabasePocketRepository transport errors', () {
    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(
        repo.getPockets(_accId),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.deposit(_accId, _pocketId, 5),
        throwsA(isA<NetworkFailure>()),
      );
    });
  });

  group('pocketRepositoryProvider', () {
    test('supabase flag selects SupabasePocketRepository', () {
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

      final PocketRepository repo = container.read(pocketRepositoryProvider);

      expect(repo, isA<SupabasePocketRepository>());
    });
  });
}
