import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_harness.dart';

/// Live checks of the tax slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`, through
/// 044) and `--dart-define-from-file=env/local.json`. Fixtures are created
/// through the repositories themselves (no privileged SQL). Never part of
/// default `flutter test`.
void main() {
  Future<Object?> failure(Future<dynamic> call) async {
    try {
      await call;
    } catch (e) {
      return e is DataFailure ? e : mapPostgrestError(e);
    }
    return null;
  }

  /// A user with one cash account (balance 0) and, in 2026, an income of
  /// 1,000,000 (March) and an expense of 200,000 (April); in 2025 an expense
  /// of 50,000. Fixed dates keep the figures independent of today.
  Future<LiveUser> seededUser() async {
    final u = await LiveHarness.signUp();
    final accounts = SupabaseAccountRepository(u.client);
    final txs = SupabaseTransactionRepository(u.client);
    await accounts.createAccount('Caja', 'cash', 'COP', 0);
    final acc = (await accounts.getAccounts()).single;
    Future<void> add(String type, double amount, DateTime date) =>
        txs.createTransaction(
          accountId: acc.id,
          amount: amount,
          type: type,
          category: type == 'income' ? 'Salario' : 'Comida',
          description: 'tax live',
          date: date,
          context: 'personal',
        );
    await add('income', 1000000, DateTime.utc(2026, 3, 10, 12));
    await add('expense', 200000, DateTime.utc(2026, 4, 10, 12));
    await add('expense', 50000, DateTime.utc(2025, 6, 10, 12));
    return u;
  }

  group('Supabase tax against the local stack', () {
    test(
      'aggregates of a year come from the caller transactions only',
      () async {
        final u = await seededUser();
        final repo = SupabaseTaxRepository(u.client);

        final s26 = await repo.getTaxStatus(2026);
        final c = s26.categories;

        expect(s26.year, 2026);
        expect(c.map((x) => x.category), hasLength(5));
        expect(c[0].currentValue, 1000000, reason: 'gross income 2026');
        expect(
          c[1].currentValue,
          750000,
          reason: 'balance: 1.0M - 0.2M - 0.05M',
        );
        expect(c[2].currentValue, 200000, reason: 'purchases 2026 only');
        expect(c[3].currentValue, 0, reason: 'no credit card');
        expect(c[4].currentValue, 1200000, reason: 'income + expense');
        expect(s26.uvtValue, 49799);
        expect(c[0].thresholdValue, 1400 * 49799);
        expect(s26.shouldDeclare, isFalse);

        final s25 = await repo.getTaxStatus(2025);
        expect(s25.categories[0].currentValue, 0, reason: 'no 2025 income');
        expect(s25.categories[2].currentValue, 50000);
        expect(s25.categories[4].currentValue, 50000);
      },
    );

    test('a year that is not seeded falls back to the Go thresholds', () async {
      final u = await seededUser();

      final status = await SupabaseTaxRepository(u.client).getTaxStatus(2150);

      expect(status.year, 2150);
      expect(status.uvtValue, 49799);
      expect(status.categories.map((c) => c.thresholdUvt), [
        1400,
        4500,
        1400,
        1400,
        1400,
      ]);
    });

    test('a seeded year keeps the seeded UVT (2024: 47065)', () async {
      final u = await LiveHarness.signUp();

      final status = await SupabaseTaxRepository(u.client).getTaxStatus(2024);

      expect(status.uvtValue, 47065);
      expect(status.categories.first.thresholdValue, 1400 * 47065);
    });

    test(
      'a custom UVT overrides the default, per year, and can be changed',
      () async {
        final u = await seededUser();
        final repo = SupabaseTaxRepository(u.client);

        await repo.updateUvtValue(2026, 40000);

        var status = await repo.getTaxStatus(2026);
        expect(status.uvtValue, 40000);
        expect(status.categories[0].thresholdValue, 1400 * 40000);
        expect(
          status.categories[0].percentage,
          closeTo(1000000 / (1400 * 40000), 1e-12),
        );
        expect(
          (await repo.getTaxStatus(2025)).uvtValue,
          49799,
          reason: 'other years keep the default',
        );

        await repo.updateUvtValue(2026, 55000.499);

        status = await repo.getTaxStatus(2026);
        expect(status.uvtValue, 55000.5, reason: 'stored with 2 decimals');

        final rows = await u.client
            .from('finanzapp_user_tax_settings')
            .select('year,uvt_value')
            .eq('user_id', u.id);
        expect(rows, hasLength(1), reason: 'upsert keeps one row per year');
      },
    );

    test(
      'should_declare follows the final categories after a custom UVT',
      () async {
        final u = await seededUser();
        final repo = SupabaseTaxRepository(u.client);
        expect((await repo.getTaxStatus(2026)).shouldDeclare, isFalse);

        // 1,000,000 >= 1400 * 700 = 980,000: only the custom UVT exceeds.
        await repo.updateUvtValue(2026, 700);
        var status = await repo.getTaxStatus(2026);
        expect(status.categories[0].isExceeded, isTrue);
        expect(status.shouldDeclare, isTrue);

        await repo.updateUvtValue(2026, 49799);
        status = await repo.getTaxStatus(2026);
        expect(status.shouldDeclare, isFalse);
      },
    );

    test('two users never see each other data or custom UVT', () async {
      final a = await seededUser();
      final b = await LiveHarness.signUp();
      final repoA = SupabaseTaxRepository(a.client);
      final repoB = SupabaseTaxRepository(b.client);
      await repoA.updateUvtValue(2026, 40000);

      final sb = await repoB.getTaxStatus(2026);

      expect(sb.uvtValue, 49799);
      expect(sb.categories.map((c) => c.currentValue), everyElement(0));
      expect(
        await b.client.from('finanzapp_user_tax_settings').select('year'),
        isEmpty,
      );

      await repoB.updateUvtValue(2026, 60000);
      expect((await repoA.getTaxStatus(2026)).uvtValue, 40000);
      expect((await repoB.getTaxStatus(2026)).uvtValue, 60000);
    });

    test('an out-of-range year is a ValidationFailure on both calls', () async {
      final u = await LiveHarness.signUp();
      final repo = SupabaseTaxRepository(u.client);

      for (final year in [1899, 2201]) {
        expect(
          await failure(repo.getTaxStatus(year)),
          isA<ValidationFailure>(),
          reason: 'get $year',
        );
        expect(
          await failure(repo.updateUvtValue(year, 50000)),
          isA<ValidationFailure>(),
          reason: 'set $year',
        );
      }
      expect(await repo.getTaxStatus(1900), isNotNull);
      expect(await repo.getTaxStatus(2200), isNotNull);
    });

    test(
      'invalid UVT values are a ValidationFailure and store nothing',
      () async {
        final u = await LiveHarness.signUp();
        final repo = SupabaseTaxRepository(u.client);

        for (final v in [0.0, -1.0, 0.004, 1e10, double.nan, double.infinity]) {
          expect(
            await failure(repo.updateUvtValue(2026, v)),
            isA<ValidationFailure>(),
            reason: 'uvt $v',
          );
        }
        expect(
          await u.client.from('finanzapp_user_tax_settings').select('year'),
          isEmpty,
        );
        expect((await repo.getTaxStatus(2026)).uvtValue, 49799);
      },
    );

    test('setting the UVT without a provisioned profile is NotFound', () async {
      final u = await LiveHarness.signUp(provision: false);
      final repo = SupabaseTaxRepository(u.client);

      expect(
        await failure(repo.updateUvtValue(2026, 50000)),
        isA<NotFoundFailure>(),
      );
      final status = await repo.getTaxStatus(2026);
      expect(status.categories.map((c) => c.currentValue), everyElement(0));
    });

    test('the client cannot write the tax tables directly', () async {
      final u = await LiveHarness.signUp();
      await SupabaseTaxRepository(u.client).updateUvtValue(2026, 50000);

      expect(
        await failure(
          u.client.from('finanzapp_user_tax_settings').insert({
            'user_id': u.id,
            'year': 2027,
            'uvt_value': 1,
          }),
        ),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          u.client
              .from('finanzapp_user_tax_settings')
              .update({'uvt_value': 1})
              .eq('user_id', u.id),
        ),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          u.client
              .from('finanzapp_tax_thresholds')
              .update({'uvt_value': 1})
              .eq('year', 2026),
        ),
        isA<ForbiddenFailure>(),
      );
    });

    test('anon cannot read the tables or call the tax rpcs', () async {
      final anon = LiveHarness.anonClient();

      for (final table in [
        'finanzapp_user_tax_settings',
        'finanzapp_tax_thresholds',
      ]) {
        expect(
          await failure(anon.from(table).select('year')),
          isA<ForbiddenFailure>(),
          reason: table,
        );
      }
      expect(
        await failure(
          anon.rpc<dynamic>('fz_tax_aggregates', params: {'p_year': 2026}),
        ),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          anon.rpc<dynamic>(
            'fz_set_user_uvt',
            params: {'p_year': 2026, 'p_uvt_value': 50000},
          ),
        ),
        isA<ForbiddenFailure>(),
      );
    });
  }, skip: LiveHarness.skipReason);
}
