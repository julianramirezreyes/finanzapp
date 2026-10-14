import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/periods/data/period_repository.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _hid = '22222222-2222-2222-2222-222222222222';
const _pid = '44444444-4444-4444-4444-444444444444';

/// One `fz_period_json` object (dates as the SQL formats them).
Map<String, dynamic> _period({
  String id = _pid,
  int year = 2026,
  int month = 5,
  String status = 'open',
}) => {
  'id': id,
  'household_id': _hid,
  'year': year,
  'month': month,
  'start_date': '$year-${month.toString().padLeft(2, '0')}-01T00:00:00Z',
  'end_date': '$year-${month.toString().padLeft(2, '0')}-31T00:00:00Z',
  'status': status,
  'created_at': '2026-05-01T10:00:00.5+00:00',
};

/// The `fz_get_settlement` / `fz_toggle_settlement` answer: money as JSON
/// numerics (integers or decimals), balanced when the parties are null.
Map<String, dynamic> _settlement({bool balanced = false}) => {
  'period_id': _pid,
  'total_amount': 1000000,
  'share_a': 750000.0,
  'share_b': 250000.5,
  'paid_by_a': 400000,
  'paid_by_b': 600000.25,
  'diff_a': -350000,
  'diff_b': 350000,
  'debtor_id': balanced ? null : _uid,
  'creditor_id': balanced ? null : 'b-user',
  'balance': balanced ? 0 : 350000.0,
  'proportion_a': 0.75,
  'proportion_b': 0.25,
};

Future<(FakeSupabaseHttp, SupabasePeriodRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabasePeriodRepository(fake.client));
}

void main() {
  group('SupabasePeriodRepository.getPeriods', () {
    test('calls fz_list_periods with only p_household_id', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_period()]),
      ]);

      await repo.getPeriods(_hid);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_periods');
      expect(fake.lastRequest.json, {'p_household_id': _hid});
    });

    test('keeps the server order and feeds Period.fromJson', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json([
          _period(id: 'p-may', month: 5, status: 'settled'),
          _period(id: 'p-apr', month: 4),
        ]),
      ]);

      final periods = await repo.getPeriods(_hid);

      expect(periods.map((p) => p.id), ['p-may', 'p-apr']);
      expect(periods.first.householdId, _hid);
      expect(periods.first.year, 2026);
      expect(periods.first.month, 5);
      expect(periods.first.status, 'settled');
      expect(periods.first.startDate, DateTime.utc(2026, 5, 1));
      expect(periods.first.endDate, DateTime.utc(2026, 5, 31));
    });

    test('an empty list is an empty result', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(<Object?>[])]);

      expect(await repo.getPeriods(_hid), isEmpty);
    });
  });

  group('SupabasePeriodRepository.createPeriod', () {
    test('sends the household, year and month', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_period())]);

      await repo.createPeriod(_hid, 2026, 5);

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_period');
      expect(fake.lastRequest.json, {
        'p_household_id': _hid,
        'p_year': 2026,
        'p_month': 5,
      });
    });

    test('is idempotent: an existing period is not an error', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json(_period(status: 'settled')),
      ]);

      await repo.createPeriod(_hid, 2026, 5);
    });
  });

  group('SupabasePeriodRepository settlement', () {
    test('getSettlement sends ONLY the period id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_settlement())]);

      await repo.getSettlement(_hid, _pid);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_get_settlement');
      expect(fake.lastRequest.json, {'p_period_id': _pid});
    });

    test('reads integer and decimal numerics as doubles', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(_settlement())]);

      final s = await repo.getSettlement(_hid, _pid);

      expect(s.totalAmount, 1000000);
      expect(s.shareA, 750000);
      expect(s.shareB, 250000.5);
      expect(s.paidByA, 400000);
      expect(s.paidByB, 600000.25);
      expect(s.diffA, -350000);
      expect(s.diffB, 350000);
      expect(s.debtorId, _uid);
      expect(s.creditorId, 'b-user');
      expect(s.balance, 350000);
    });

    test('a balanced settlement has empty debtor and creditor', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json(_settlement(balanced: true)),
      ]);

      final s = await repo.getSettlement(_hid, _pid);

      expect(s.debtorId, '');
      expect(s.creditorId, '');
      expect(s.balance, 0);
    });

    test(
      'executeSettlement is the TOGGLE rpc with only the period id',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.json(_settlement()),
        ]);

        await repo.executeSettlement(_hid, _pid);

        expect(fake.requests, hasLength(1));
        expect(fake.lastRequest.method, 'POST');
        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_toggle_settlement');
        expect(fake.lastRequest.json, {'p_period_id': _pid});
      },
    );

    test('every call without a session sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabasePeriodRepository(fake.client);

      for (final call in <Future<void> Function()>[
        () => repo.getPeriods(_hid),
        () => repo.createPeriod(_hid, 2026, 5),
        () => repo.getSettlement(_hid, _pid),
        () => repo.executeSettlement(_hid, _pid),
      ]) {
        await expectLater(call(), throwsA(isA<UnauthenticatedFailure>()));
      }
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabasePeriodRepository error mapping', () {
    test('FZ423 on settle (locked period) is PeriodClosedFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          423,
          code: 'FZ423',
          message: 'El periodo está bloqueado',
        ),
      ]);

      await expectLater(
        repo.executeSettlement(_hid, _pid),
        throwsA(
          isA<PeriodClosedFailure>().having(
            (f) => f.message,
            'message',
            'El periodo está bloqueado',
          ),
        ),
      );
    });

    test('FZ403 (not an active member) is Forbidden on every call', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'No tienes acceso a este periodo',
        ),
      ]);

      for (final call in <Future<Object?> Function()>[
        () => repo.getPeriods(_hid),
        () => repo.createPeriod(_hid, 2026, 5),
        () => repo.getSettlement(_hid, _pid),
        () => repo.executeSettlement(_hid, _pid),
      ]) {
        await expectLater(call(), throwsA(isA<ForbiddenFailure>()));
      }
    });

    test('FZ400 (month outside 1..12) is ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El mes debe estar entre 1 y 12',
        ),
      ]);

      await expectLater(
        repo.createPeriod(_hid, 2026, 13),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.getPeriods(_hid),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('offline and timeout are NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(repo.getPeriods(_hid), throwsA(isA<NetworkFailure>()));
      await expectLater(
        repo.getSettlement(_hid, _pid),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_periods exploded',
        ),
      ]);

      await expectLater(
        repo.getPeriods(_hid),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_periods')),
          ),
        ),
      );
    });

    test('malformed payloads are DataFailures, not raw cast errors', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json({'not': 'a list'}),
        FakeResponse.json(<Object?>[
          {'id': 'x'},
        ]),
        FakeResponse.json({'total_amount': 1}),
        FakeResponse.json(<Object?>[]),
      ]);

      await expectLater(repo.getPeriods(_hid), throwsA(isA<DataFailure>()));
      await expectLater(repo.getPeriods(_hid), throwsA(isA<DataFailure>()));
      await expectLater(
        repo.getSettlement(_hid, _pid),
        throwsA(isA<DataFailure>()),
      );
      await expectLater(
        repo.getSettlement(_hid, _pid),
        throwsA(isA<DataFailure>()),
      );
    });
  });

  group('periodRepositoryProvider', () {
    test('supabase flag selects SupabasePeriodRepository', () {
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

      final PeriodRepository repo = container.read(periodRepositoryProvider);

      expect(repo, isA<SupabasePeriodRepository>());
    });
  });
}
