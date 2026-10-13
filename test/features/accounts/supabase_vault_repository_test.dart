import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _accId = '22222222-2222-2222-2222-222222222222';
const _itemId = '33333333-3333-3333-3333-333333333333';

/// A vault item as PostgREST returns it once `data` is cast to text.
Map<String, dynamic> _row({
  String id = _itemId,
  String data = '{"card_type":"credit","cutoff_days":[15]}',
}) => {
  'id': id,
  'account_id': _accId,
  'title': 'Visa',
  'data': data,
  'is_card': true,
  'card_type': 'credit',
  'created_at': '2026-03-01T10:00:00+00:00',
  'updated_at': '2026-03-02T11:30:00+00:00',
};

Future<(FakeSupabaseHttp, SupabaseVaultRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseVaultRepository(fake.client));
}

void main() {
  group('SupabaseVaultRepository.getVaultItems', () {
    test('selects live items of the account with data cast to text', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(), _row(id: 'i2')]),
      ]);

      final items = await repo.getVaultItems(_accId);

      expect(fake.lastRequest.method, 'GET');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_account_vault');
      expect(
        fake.lastRequest.query['select'],
        'id,account_id,title,data:data::text,is_card,card_type,created_at,'
        'updated_at,finanzapp_accounts!inner(user_id)',
      );
      expect(fake.lastRequest.query['account_id'], 'eq.$_accId');
      expect(fake.lastRequest.query['finanzapp_accounts.user_id'], 'eq.$_uid');
      expect(fake.lastRequest.query['deleted_at'], 'is.null');
      expect(fake.lastRequest.query['order'], 'created_at.desc.nullslast');
      expect(items.map((i) => i.id), [_itemId, 'i2']);
      expect(items.first.data, isA<String>());
      expect(items.first.cardType, 'credit');
      expect(items.first.cutoffDays, [15]);
      expect(items.first.createdAt, DateTime.utc(2026, 3, 1, 10));
    });

    test('an empty vault is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(await repo.getVaultItems(_accId), isEmpty);
    });
  });

  group('SupabaseVaultRepository.createVaultItem / updateVaultItem', () {
    test('create calls fz_create_vault_item with the data string', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createVaultItem(
        _accId,
        'Visa',
        '{"card_type":"credit"}',
        true,
      );

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_vault_item');
      expect(fake.lastRequest.json, {
        'p_account_id': _accId,
        'p_title': 'Visa',
        'p_data': '{"card_type":"credit"}',
        'p_is_card': true,
      });
    });

    test('update calls fz_update_vault_item without the account id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.updateVaultItem(_accId, _itemId, 'Master', '{"a":1}', false);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_vault_item');
      expect(fake.lastRequest.json, {
        'p_item_id': _itemId,
        'p_title': 'Master',
        'p_data': '{"a":1}',
        'p_is_card': false,
      });
    });

    test(
      'FZ400 (invalid data) is a ValidationFailure with the message',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            400,
            code: 'FZ400',
            message: 'Los datos del elemento no son un JSON válido',
          ),
        ]);

        await expectLater(
          repo.createVaultItem(_accId, 'x', 'not json', false),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.message,
              'message',
              'Los datos del elemento no son un JSON válido',
            ),
          ),
        );
      },
    );

    test(
      'FZ403 (foreign account or archived item) is ForbiddenFailure',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            403,
            code: 'FZ403',
            message: 'La tarjeta no pertenece al usuario',
          ),
        ]);

        await expectLater(
          repo.updateVaultItem(_accId, _itemId, 't', '{}', false),
          throwsA(isA<ForbiddenFailure>()),
        );
      },
    );
  });

  group('SupabaseVaultRepository.deleteVaultItem (delete card 412)', () {
    test('FZ412 maps to HasMovementsFailure keeping the message', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          412,
          code: 'FZ412',
          message: 'No puedes eliminar una tarjeta con movimientos asociados',
        ),
      ]);

      await expectLater(
        repo.deleteVaultItem(_accId, _itemId),
        throwsA(
          isA<HasMovementsFailure>().having(
            (f) => f.message,
            'message',
            'No puedes eliminar una tarjeta con movimientos asociados',
          ),
        ),
      );
    });

    test('calls fz_delete_vault_item with the item id on success', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deleteVaultItem(_accId, _itemId);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_vault_item');
      expect(fake.lastRequest.json, {'p_item_id': _itemId});
    });

    test('FZ403 is ForbiddenFailure, not HasMovementsFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'La tarjeta no pertenece al usuario',
        ),
      ]);

      await expectLater(
        repo.deleteVaultItem(_accId, _itemId),
        throwsA(isA<ForbiddenFailure>()),
      );
    });
  });

  group('SupabaseVaultRepository settle / archive', () {
    test(
      'settleCardDebt calls fz_settle_vault_card and returns the number',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(283530.0)]);

        final amount = await repo.settleCardDebt(_accId, _itemId);

        expect(fake.lastRequest.method, 'POST');
        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_settle_vault_card');
        expect(fake.lastRequest.json, {'p_item_id': _itemId});
        expect(amount, 283530.0);
      },
    );

    test('settleCardDebt accepts an integer and a zero (idempotent)', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json(300000),
        FakeResponse.json(0),
      ]);

      expect(await repo.settleCardDebt(_accId, _itemId), 300000.0);
      expect(await repo.settleCardDebt(_accId, _itemId), 0.0);
    });

    test('settleCardDebt treats a null result as zero', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(null)]);

      expect(await repo.settleCardDebt(_accId, _itemId), 0.0);
    });

    test('FZ404/FZ403 on settle surface typed failures', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(403, code: 'FZ403', message: 'No es tuya'),
      ]);

      await expectLater(
        repo.settleCardDebt(_accId, _itemId),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('archiveCard calls fz_archive_vault_item', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.archiveCard(_accId, _itemId);

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_archive_vault_item');
      expect(fake.lastRequest.json, {'p_item_id': _itemId});
    });

    test('FZ404 on archive is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(404, code: 'FZ404', message: 'No existe'),
      ]);

      await expectLater(
        repo.archiveCard(_accId, _itemId),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseVaultRepository.getVaultDebtSummary', () {
    test('calls fz_vault_debt_summary and returns the maps', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([
          {
            'vault_card_id': _itemId,
            'card_title': 'Visa',
            'total_debt': 300000,
            'month_debt': 120000.5,
            'cutoff_days': [15],
            'days_until_cutoff': 4,
            'installments': 1,
          },
        ]),
      ]);

      final summary = await repo.getVaultDebtSummary(_accId);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_vault_debt_summary');
      expect(fake.lastRequest.json, {'p_account_id': _accId});
      expect(summary, hasLength(1));
      expect(summary.single['vault_card_id'], _itemId);
      expect(summary.single['total_debt'], 300000);
      expect(summary.single['month_debt'], 120000.5);
    });

    test('an account without cards is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(await repo.getVaultDebtSummary(_accId), isEmpty);
    });

    test('a null result is treated as an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(null)]);

      expect(await repo.getVaultDebtSummary(_accId), isEmpty);
    });

    test('FZ403 for a foreign account is ForbiddenFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'La cuenta no pertenece al usuario',
        ),
      ]);

      await expectLater(
        repo.getVaultDebtSummary(_accId),
        throwsA(isA<ForbiddenFailure>()),
      );
    });
  });

  group('SupabaseVaultRepository transport errors', () {
    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(
        repo.getVaultItems(_accId),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.deleteVaultItem(_accId, _itemId),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.archiveCard(_accId, _itemId),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_account_vault exploded',
        ),
      ]);

      await expectLater(
        repo.getVaultDebtSummary(_accId),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_account_vault')),
          ),
        ),
      );
    });
  });

  group('vaultRepositoryProvider', () {
    test('supabase flag selects SupabaseVaultRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.vault: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final VaultRepository repo = container.read(vaultRepositoryProvider);

      expect(repo, isA<SupabaseVaultRepository>());
    });
  });
}
