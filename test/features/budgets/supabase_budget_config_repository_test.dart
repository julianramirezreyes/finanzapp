import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

/// A config as `fz_budget_config_to_json` returns it.
Map<String, dynamic> _row({String? householdId, String? userId = _uid}) => {
  'id': 'cfg-1',
  'household_id': householdId,
  'user_id': householdId == null ? userId : null,
  'income_a': 4000000,
  'income_b': 1000000.5,
  'personal_income': 0,
  'pct_expense': 50,
  'pct_savings': 30,
  'pct_investment': 20,
  'split_method': 'proportional',
  'custom_split_a': 0.5,
  'custom_split_b': 0.5,
  'updated_at': '2026-03-10T15:31:00.123456+00:00',
};

Future<(FakeSupabaseHttp, SupabaseBudgetConfigRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseBudgetConfigRepository(fake.client));
}

void main() {
  group('SupabaseBudgetConfigRepository.getConfig', () {
    test('personal config calls fz_get_budget_config', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      final config = await repo.getConfig('personal');

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_get_budget_config');
      expect(fake.lastRequest.json, {'p_type': 'personal'});
      expect(config.id, 'cfg-1');
      expect(config.userId, _uid);
      expect(config.incomeB, 1000000.5);
      expect(config.pctSavings, 30);
    });

    test('household config sends p_household_id', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json(_row(householdId: 'house-1')),
      ]);

      final config = await repo.getConfig('household', householdId: 'house-1');

      expect(fake.lastRequest.json, {
        'p_type': 'household',
        'p_household_id': 'house-1',
      });
      expect(config.householdId, 'house-1');
    });

    test(
      'no config yet (null) returns an empty config, not a failure',
      () async {
        final (_, repo) = await _signedIn([FakeResponse.json(null)]);

        final config = await repo.getConfig('personal', householdId: 'hh-1');

        expect(config.id, '');
        expect(config.householdId, 'hh-1');
        expect(config.pctExpense, 50);
      },
    );

    test('FZ403 for a household you do not belong to is Forbidden', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(403, code: 'FZ403', message: 'No tienes acceso'),
      ]);
      await expectLater(
        repo.getConfig('household', householdId: 'house-9'),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);
      await expectLater(
        repo.getConfig('personal'),
        throwsA(isA<NetworkFailure>()),
      );
    });
  });

  group('SupabaseBudgetConfigRepository.upsertConfig', () {
    test('sends the config JSON as p and parses the saved row', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);
      final config = BudgetConfig(
        id: '',
        userId: _uid,
        incomeA: 4000000,
        pctExpense: 50,
        pctSavings: 30,
        pctInvestment: 20,
        updatedAt: DateTime.utc(2026, 3, 10),
      );

      final saved = await repo.upsertConfig(config);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_upsert_budget_config');
      final p = fake.lastRequest.json['p'] as Map<String, dynamic>;
      expect(p['income_a'], 4000000);
      expect(p['pct_expense'], 50);
      expect(p['pct_savings'], 30);
      expect(p['pct_investment'], 20);
      expect(p['split_method'], 'proportional');
      expect(p.containsKey('id'), isFalse);
      expect(saved.id, 'cfg-1');
    });

    test('FZ400 (percentages do not sum to 100) is Validation', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'Los porcentajes deben sumar 100',
        ),
      ]);
      await expectLater(
        repo.upsertConfig(
          BudgetConfig(id: '', pctExpense: 60, updatedAt: DateTime.utc(2026)),
        ),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.message,
            'message',
            'Los porcentajes deben sumar 100',
          ),
        ),
      );
    });

    test('FZ403 (not an active member) is Forbidden', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(403, code: 'FZ403', message: 'No tienes acceso'),
      ]);
      await expectLater(
        repo.upsertConfig(
          BudgetConfig(
            id: '',
            householdId: 'house-9',
            updatedAt: DateTime.utc(2026),
          ),
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);
      await expectLater(
        repo.upsertConfig(BudgetConfig(id: '', updatedAt: DateTime.utc(2026))),
        throwsA(isA<NetworkFailure>()),
      );
    });
  });

  group('budgetConfigRepositoryProvider (supabase flag)', () {
    test('selects SupabaseBudgetConfigRepository', () async {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.budgets: 'supabase'},
            ),
          ),
          supabaseClientProvider.overrideWithValue(fake.client),
        ],
      );
      addTearDown(container.dispose);

      expect(
        container.read(budgetConfigRepositoryProvider),
        isA<SupabaseBudgetConfigRepository>(),
      );
    });
  });
}
