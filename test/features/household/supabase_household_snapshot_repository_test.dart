import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _hid = '22222222-2222-2222-2222-222222222222';
const _sid = '55555555-5555-5555-5555-555555555555';
const _iid = '66666666-6666-6666-6666-666666666666';

Map<String, dynamic> _snapshotJson() => {
  'id': _sid,
  'household_id': _hid,
  'year': 2026,
  'month': 5,
  'status': 'open',
  'total_income_a': 3000000,
  'total_income_b': 1000000.5,
  'total_expenses': 1000000,
  'balance': 3000000.5,
  'created_at': '2026-05-31T23:59:59.000000Z',
  'updated_at': '2026-06-01T00:00:00.000000Z',
};

Map<String, dynamic> _itemJson({
  String id = _iid,
  Object? description = 'Mercado',
  Object? category = 'Comida',
  Object? userId = _uid,
  Object? originalTransactionId = 'tx-1',
}) => {
  'id': id,
  'snapshot_id': _sid,
  'original_transaction_id': originalTransactionId,
  'user_id': userId,
  'amount': 400000.25,
  'type': 'expense',
  'description': description,
  'category': category,
  'date': '2026-05-31T23:59:59.000000Z',
  'is_excluded': false,
  'created_at': '2026-05-31T23:59:59.000000Z',
};

Future<(FakeSupabaseHttp, SupabaseHouseholdSnapshotRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseHouseholdSnapshotRepository(fake.client));
}

void main() {
  group('SupabaseHouseholdSnapshotRepository.getSnapshot', () {
    test(
      'calls fz_get_household_snapshot with household, year, month',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.json({
            'snapshot': _snapshotJson(),
            'items': <Object?>[],
          }),
        ]);

        await repo.getSnapshot(_hid, 2026, 5);

        expect(fake.requests, hasLength(1));
        expect(fake.lastRequest.method, 'POST');
        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_get_household_snapshot');
        expect(fake.lastRequest.json, {
          'p_household_id': _hid,
          'p_year': 2026,
          'p_month': 5,
        });
      },
    );

    test(
      'returns typed snapshot and items, numerics read as doubles',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json({
            'snapshot': _snapshotJson(),
            'items': [_itemJson(), _itemJson(id: 'i-2')],
          }),
        ]);

        final result = await repo.getSnapshot(_hid, 2026, 5);

        final snapshot = result['snapshot'] as HouseholdSnapshot;
        final items = result['items'] as List<HouseholdItem>;
        expect(snapshot.id, _sid);
        expect(snapshot.householdId, _hid);
        expect(snapshot.year, 2026);
        expect(snapshot.month, 5);
        expect(snapshot.status, 'open');
        expect(snapshot.totalIncomeA, 3000000);
        expect(snapshot.totalIncomeB, 1000000.5);
        expect(snapshot.totalExpenses, 1000000);
        expect(snapshot.balance, 3000000.5);
        expect(items.map((i) => i.id), [_iid, 'i-2'], reason: 'server order');
        expect(items.first.amount, 400000.25);
        expect(items.first.type, 'expense');
        expect(items.first.isExcluded, isFalse);
        expect(items.first.date, DateTime.utc(2026, 5, 31, 23, 59, 59));
      },
    );

    test('an empty snapshot has no items', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json({'snapshot': _snapshotJson(), 'items': <Object?>[]}),
      ]);

      final result = await repo.getSnapshot(_hid, 2026, 5);

      expect(result['items'], isEmpty);
    });

    test('JSON nulls in optional item fields stay null', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json({
          'snapshot': _snapshotJson(),
          'items': [
            _itemJson(
              description: null,
              category: null,
              userId: null,
              originalTransactionId: null,
            ),
          ],
        }),
      ]);

      final item =
          (await repo.getSnapshot(_hid, 2026, 5))['items']
              as List<HouseholdItem>;

      expect(item.single.description, isNull);
      expect(item.single.category, isNull);
      expect(item.single.userId, isNull);
      expect(item.single.originalTransactionId, isNull);
    });

    test('FZ404 (month not started) is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Este mes no tiene historial',
        ),
      ]);

      await expectLater(
        repo.getSnapshot(_hid, 2026, 5),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseHouseholdSnapshotRepository mutations', () {
    test(
      'syncSnapshot sends household, year, month and returns the id',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(_sid)]);

        final id = await repo.syncSnapshot(_hid, 2026, 5);

        expect(id, _sid);
        expect(fake.lastRequest.method, 'POST');
        expect(
          fake.lastRequest.path,
          '/rest/v1/rpc/fz_sync_household_snapshot',
        );
        expect(fake.lastRequest.json, {
          'p_household_id': _hid,
          'p_year': 2026,
          'p_month': 5,
        });
      },
    );

    test('clearSnapshot sends household, year and month', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.clearSnapshot(_hid, 2026, 5);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_clear_household_snapshot');
      expect(fake.lastRequest.json, {
        'p_household_id': _hid,
        'p_year': 2026,
        'p_month': 5,
      });
    });

    test('updateItem sends ONLY the item id and the new values', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.updateItem(_iid, 125000.5, 'Mercado', true);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_household_item');
      expect(fake.lastRequest.json, {
        'p_item_id': _iid,
        'p_amount': 125000.5,
        'p_description': 'Mercado',
        'p_is_excluded': true,
      });
    });

    test('a non-finite amount is rejected before any request', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await expectLater(
        repo.updateItem(_iid, double.nan, 'x', false),
        throwsA(isA<ValidationFailure>()),
      );
      expect(fake.requests, isEmpty);
    });

    test('deleteItem sends ONLY the item id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deleteItem(_iid);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_household_item');
      expect(fake.lastRequest.json, {'p_item_id': _iid});
    });

    test('every call without a session sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseHouseholdSnapshotRepository(fake.client);

      for (final call in <Future<Object?> Function()>[
        () => repo.getSnapshot(_hid, 2026, 5),
        () => repo.syncSnapshot(_hid, 2026, 5),
        () => repo.clearSnapshot(_hid, 2026, 5),
        () => repo.updateItem(_iid, 1, 'x', false),
        () => repo.deleteItem(_iid),
      ]) {
        await expectLater(call(), throwsA(isA<UnauthenticatedFailure>()));
      }
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseHouseholdSnapshotRepository error mapping', () {
    test('FZ423 on every mutation is PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está liquidado y no admite cambios',
        ),
      ]);

      for (final call in <Future<Object?> Function()>[
        () => repo.syncSnapshot(_hid, 2026, 5),
        () => repo.clearSnapshot(_hid, 2026, 5),
        () => repo.updateItem(_iid, 1, 'x', false),
        () => repo.deleteItem(_iid),
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<PeriodClosedFailure>().having(
              (f) => f.message,
              'message',
              'El periodo está liquidado y no admite cambios',
            ),
          ),
        );
      }
    });

    test('FZ403 (not an active member) is Forbidden', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'No tienes acceso a este hogar',
        ),
      ]);

      await expectLater(
        repo.getSnapshot(_hid, 2026, 5),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('FZ400 (amount <= 0 / month out of range) is Validation', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El monto debe ser mayor a cero',
        ),
      ]);

      await expectLater(
        repo.updateItem(_iid, 0, 'x', false),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.syncSnapshot(_hid, 2026, 5),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('offline and timeout are NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.getSnapshot(_hid, 2026, 5),
        throwsA(isA<NetworkFailure>()),
      );
      await expectLater(repo.deleteItem(_iid), throwsA(isA<NetworkFailure>()));
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_household_items exploded',
        ),
      ]);

      await expectLater(
        repo.syncSnapshot(_hid, 2026, 5),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_household_items')),
          ),
        ),
      );
    });

    test('malformed payloads are DataFailures, not raw cast errors', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json({'items': <Object?>[]}),
        FakeResponse.json(<Object?>[]),
        FakeResponse.json({'snapshot': _snapshotJson(), 'items': 'nope'}),
        FakeResponse.json(<String, Object?>{'id': _sid}),
      ]);

      for (var i = 0; i < 3; i++) {
        await expectLater(
          repo.getSnapshot(_hid, 2026, 5),
          throwsA(isA<DataFailure>()),
        );
      }
      await expectLater(
        repo.syncSnapshot(_hid, 2026, 5),
        throwsA(isA<DataFailure>()),
      );
    });
  });

  group('householdSnapshotRepositoryProvider', () {
    test('supabase flag selects SupabaseHouseholdSnapshotRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.household: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final HouseholdSnapshotRepository repo = container.read(
        householdSnapshotRepositoryProvider,
      );

      expect(repo, isA<SupabaseHouseholdSnapshotRepository>());
    });
  });
}
