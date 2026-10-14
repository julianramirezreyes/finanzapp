import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/history/data/history_repository.dart';
import 'package:finanzapp_v2/features/history/data/supabase_history_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

/// The `fz_personal_history` answer: money as JSON numbers, `count` as an
/// integer and the 20-key transaction rows.
Map<String, dynamic> _personal({List<Object?>? rows}) => {
  'total_income': 1000000,
  'total_expense': 250000.5,
  'expense_personal': 200000.5,
  'expense_household': 50000,
  'movements': 1500001,
  'balance': 749999.5,
  'count': rows?.length ?? 2,
  'transactions':
      rows ??
      <Object?>[
        {'id': 't1'},
        {'id': 't2'},
      ],
};

Map<String, dynamic> _yearly() => {
  'total_income': 1200000,
  'total_expense': 300000,
  'balance': 900000,
  'personal_income': 1000000,
  'personal_expense': 250000,
  'household_income': 200000,
  'household_expense': 50000,
};

Future<(FakeSupabaseHttp, SupabaseHistoryRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseHistoryRepository(fake.client));
}

void main() {
  group('SupabaseHistoryRepository.getPersonalHistory', () {
    test('calls fz_personal_history with p_month and p_year only', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_personal())]);

      await repo.getPersonalHistory(month: 6, year: 2026);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_personal_history');
      expect(fake.lastRequest.json, {'p_month': 6, 'p_year': 2026});
    });

    test('omits nulls so the server defaults to the Bogota month', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json(_personal()),
        FakeResponse.json(_personal()),
      ]);

      await repo.getPersonalHistory();
      expect(fake.lastRequest.json, isEmpty);

      await repo.getPersonalHistory(month: 3);
      expect(fake.lastRequest.json, {'p_month': 3});
    });

    test('feeds the payload to PersonalHistorySummary.fromJson', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(_personal())]);

      final s = await repo.getPersonalHistory(month: 6, year: 2026);

      expect(s.totalIncome, 1000000);
      expect(s.totalExpense, 250000.5);
      expect(s.expensePersonal, 200000.5);
      expect(s.expenseHousehold, 50000);
      expect(s.movements, 1500001);
      expect(s.balance, 749999.5);
      expect(s.count, 2);
      expect(s.transactions, hasLength(2));
    });

    test('an empty month is a zero summary with no rows', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json({
          'total_income': 0,
          'total_expense': 0,
          'expense_personal': 0,
          'expense_household': 0,
          'movements': 0,
          'balance': 0,
          'count': 0,
          'transactions': <Object?>[],
        }),
      ]);

      final s = await repo.getPersonalHistory(month: 1, year: 2026);

      expect(s.count, 0);
      expect(s.transactions, isEmpty);
      expect(s.balance, 0);
    });

    test('without a session it is Unauthenticated and sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseHistoryRepository(fake.client);

      await expectLater(
        repo.getPersonalHistory(month: 6, year: 2026),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseHistoryRepository.getYearlySummary', () {
    test('calls fz_yearly_summary with p_year only', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_yearly())]);

      await repo.getYearlySummary(year: 2026);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_yearly_summary');
      expect(fake.lastRequest.json, {'p_year': 2026});
    });

    test('omits a null year', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_yearly())]);

      await repo.getYearlySummary();

      expect(fake.lastRequest.json, isEmpty);
    });

    test('feeds the payload to YearlySummary.fromJson', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(_yearly())]);

      final s = await repo.getYearlySummary(year: 2026);

      expect(s.totalIncome, 1200000);
      expect(s.totalExpense, 300000);
      expect(s.balance, 900000);
      expect(s.personalIncome, 1000000);
      expect(s.personalExpense, 250000);
      expect(s.householdIncome, 200000);
      expect(s.householdExpense, 50000);
    });

    test('without a session it is Unauthenticated and sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseHistoryRepository(fake.client);

      await expectLater(
        repo.getYearlySummary(year: 2026),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseHistoryRepository error mapping', () {
    test('FZ400 (month or year out of range) is ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El mes debe estar entre 1 y 12',
        ),
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El año debe estar entre 1900 y 2200',
        ),
      ]);

      await expectLater(
        repo.getPersonalHistory(month: 13, year: 2026),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.message,
            'message',
            'El mes debe estar entre 1 y 12',
          ),
        ),
      );
      await expectLater(
        repo.getYearlySummary(year: 1800),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.getPersonalHistory(month: 6, year: 2026),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('offline is NetworkFailure on both calls', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(
        repo.getPersonalHistory(month: 6, year: 2026),
        throwsA(isA<NetworkFailure>()),
      );
      await expectLater(
        repo.getYearlySummary(year: 2026),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.getYearlySummary(year: 2026),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_transactions exploded',
        ),
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_transactions exploded',
        ),
      ]);

      for (final call in [
        () => repo.getPersonalHistory(month: 6, year: 2026),
        () => repo.getYearlySummary(year: 2026),
      ]) {
        await expectLater(
          call(),
          throwsA(
            isA<UnknownFailure>().having(
              (f) => f.message,
              'message',
              isNot(contains('finanzapp_transactions')),
            ),
          ),
        );
      }
    });

    test(
      'a malformed payload is a DataFailure, not a raw cast error',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json({'total_income': 1}),
          FakeResponse.json(<Object?>[]),
        ]);

        await expectLater(
          repo.getPersonalHistory(month: 6, year: 2026),
          throwsA(isA<DataFailure>()),
        );
        await expectLater(
          repo.getYearlySummary(year: 2026),
          throwsA(isA<DataFailure>()),
        );
      },
    );
  });

  group('historyRepositoryProvider', () {
    test('supabase flag selects SupabaseHistoryRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.history: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final HistoryRepository repo = container.read(historyRepositoryProvider);

      expect(repo, isA<SupabaseHistoryRepository>());
    });
  });
}
