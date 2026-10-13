import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

/// A budget as `fz_budget_to_json` returns it (Go keys, `limit_amount`).
Map<String, dynamic> _row({
  String id = 'b-1',
  num limit = 200000,
  num current = 50000.5,
  int order = 0,
  String? householdId,
}) => {
  'id': id,
  'user_id': _uid,
  'household_id': householdId,
  'category': 'Didi',
  'type': 'expense',
  'target_amount': null,
  'current_amount': current,
  'target_date': null,
  'icon': null,
  'color': null,
  'is_archived': false,
  'limit_amount': limit,
  'period': 'monthly',
  'months': 1,
  'is_recurrent': true,
  'monthly_quota': limit,
  'display_order': order,
  'created_at': '2026-03-10T15:31:00.123456+00:00',
};

Budget _budget(String id, int displayOrder) => Budget(
  id: id,
  userId: _uid,
  category: 'Goal $id',
  limitAmount: 100000,
  period: 'monthly',
  displayOrder: displayOrder,
);

Future<(FakeSupabaseHttp, SupabaseBudgetRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseBudgetRepository(fake.client));
}

void main() {
  group('SupabaseBudgetRepository.getBudgets', () {
    test('personal list calls fz_list_budgets without a household', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(), _row(id: 'b-2', order: 1)]),
      ]);

      final list = await repo.getBudgets();

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_budgets');
      expect(fake.lastRequest.json, isEmpty);
      expect(list.map((b) => b.id), ['b-1', 'b-2']);
      expect(list.first.limitAmount, 200000);
      expect(list.first.currentAmount, 50000.5);
      expect(list.first.isRecurrent, isTrue);
      expect(list.last.displayOrder, 1);
    });

    test('household list sends p_household_id', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(householdId: 'house-1')]),
      ]);

      await repo.getBudgets(householdId: 'house-1');

      expect(fake.lastRequest.json, {'p_household_id': 'house-1'});
    });

    test('an empty result is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(<dynamic>[])]);
      expect(await repo.getBudgets(), isEmpty);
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
        repo.getBudgets(householdId: 'house-9'),
        throwsA(isA<ForbiddenFailure>()),
      );
    });
  });

  group('SupabaseBudgetRepository.createBudget', () {
    test('personal recurrent budget sends the Http payload', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createBudget(
        category: 'Didi',
        amount: 200000,
        period: 'monthly',
        isRecurrent: true,
      );

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_budget');
      expect(fake.lastRequest.json, {
        'p': {
          'category': 'Didi',
          'amount': 200000,
          'period': 'monthly',
          'type': 'expense',
          'target_amount': null,
          'target_date': null,
          'icon': null,
          'color': null,
          'months': 1,
          'is_recurrent': true,
          'household_id': null,
        },
      });
    });

    test('goal sends months, plain-date target and household', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createBudget(
        category: 'Viaje',
        amount: 600000,
        period: 'monthly',
        type: 'saving',
        targetAmount: 600000,
        targetDate: DateTime.utc(2026, 9, 30, 23, 59),
        months: 6,
        icon: 'plane',
        color: '#ff0000',
        householdId: 'house-1',
      );

      final p = (fake.lastRequest.json['p'] as Map<String, dynamic>);
      expect(p['months'], 6);
      expect(p['is_recurrent'], false);
      expect(p['type'], 'saving');
      expect(p['target_amount'], 600000);
      expect(p['target_date'], '2026-09-30');
      expect(p['icon'], 'plane');
      expect(p['color'], '#ff0000');
      expect(p['household_id'], 'house-1');
    });

    test('FZ400 is a ValidationFailure with the SQL message', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El monto del presupuesto no puede ser negativo',
        ),
      ]);
      await expectLater(
        repo.createBudget(category: 'x', amount: -1, period: 'monthly'),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.message,
            'message',
            'El monto del presupuesto no puede ser negativo',
          ),
        ),
      );
    });

    test('FZ403 (household you do not belong to) is Forbidden', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(403, code: 'FZ403', message: 'No tienes acceso'),
      ]);
      await expectLater(
        repo.createBudget(
          category: 'x',
          amount: 1,
          period: 'monthly',
          householdId: 'house-9',
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
    });
  });

  group('SupabaseBudgetRepository.updateBudget', () {
    test('calls fz_update_budget with the id apart', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);
      final budget = Budget(
        id: 'b-1',
        userId: _uid,
        category: 'Didi',
        limitAmount: 250000,
        period: 'monthly',
        targetDate: DateTime.utc(2026, 12, 31),
        months: 3,
        isRecurrent: false,
      );

      await repo.updateBudget(budget, householdId: 'house-1');

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_budget');
      final body = fake.lastRequest.json;
      expect(body['p_id'], 'b-1');
      final p = body['p'] as Map<String, dynamic>;
      expect(p['amount'], 250000);
      expect(p['target_date'], '2026-12-31');
      expect(p['months'], 3);
      expect(p['household_id'], 'house-1');
      expect(p.containsKey('id'), isFalse);
    });

    test('FZ404 is a NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Presupuesto no encontrado',
        ),
      ]);
      await expectLater(
        repo.updateBudget(_budget('b-9', 0)),
        throwsA(isA<NotFoundFailure>()),
      );
    });
  });

  group('SupabaseBudgetRepository.deleteBudget', () {
    test('calls fz_delete_budget with the id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.deleteBudget('b-1');

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_budget');
      expect(fake.lastRequest.json, {'p_id': 'b-1'});
    });

    test('FZ404 (missing or foreign) is a NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Presupuesto no encontrado',
        ),
      ]);
      await expectLater(
        repo.deleteBudget('b-9'),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test(
      'FZ423 (linked transaction in a settled period) is PeriodClosed',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(423, code: 'FZ423', message: 'Periodo liquidado'),
        ]);
        await expectLater(
          repo.deleteBudget('b-1'),
          throwsA(isA<PeriodClosedFailure>()),
        );
      },
    );
  });

  group('SupabaseBudgetRepository.reorderBudgets', () {
    test('keeps immutable expected_order values with the new order', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.reorderBudgets([_budget('goal-2', 1), _budget('goal-1', 0)]);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_reorder_budgets');
      expect(fake.lastRequest.json, {
        'p_household_id': null,
        'p_items': [
          {'id': 'goal-2', 'order': 0, 'expected_order': 1},
          {'id': 'goal-1', 'order': 1, 'expected_order': 0},
        ],
      });
    });

    test('household reorder sends the captured household scope', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.reorderBudgets([
        _budget('b', 1),
        _budget('a', 0),
      ], householdId: 'house-1');

      expect(fake.lastRequest.json['p_household_id'], 'house-1');
      expect((fake.lastRequest.json['p_items'] as List), hasLength(2));
    });

    test('FZ409 (stale expected_order) is a ConflictFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          409,
          code: 'FZ409',
          message: 'El orden cambió, recarga e intenta de nuevo',
        ),
      ]);
      await expectLater(
        repo.reorderBudgets([_budget('goal-1', 0)]),
        throwsA(
          isA<ConflictFailure>().having(
            (f) => f.message,
            'message',
            'El orden cambió, recarga e intenta de nuevo',
          ),
        ),
      );
    });

    test(
      'FZ403 (foreign budget) is a ForbiddenFailure, not a conflict',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(403, code: 'FZ403', message: 'Presupuesto ajeno'),
        ]);
        await expectLater(
          repo.reorderBudgets([_budget('goal-1', 0)]),
          throwsA(
            allOf(isA<ForbiddenFailure>(), isNot(isA<ConflictFailure>())),
          ),
        );
      },
    );

    test('FZ400 (partial or duplicate batch) is a ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(400, code: 'FZ400', message: 'Lote incompleto'),
      ]);
      await expectLater(
        repo.reorderBudgets([_budget('goal-1', 0)]),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('a server error is a DataFailure but never a conflict', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(500, code: 'XX000', message: 'boom'),
      ]);
      await expectLater(
        repo.reorderBudgets([_budget('goal-1', 0)]),
        throwsA(allOf(isA<DataFailure>(), isNot(isA<ConflictFailure>()))),
      );
    });
  });

  group('SupabaseBudgetRepository error mapping', () {
    test(
      'expired JWT signs the user out and surfaces Unauthenticated',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.error(401, code: 'PGRST301', message: 'JWT expired'),
        ]);
        await expectLater(
          repo.getBudgets(),
          throwsA(isA<UnauthenticatedFailure>()),
        );
        expect(fake.client.auth.currentSession, isNull);
      },
    );

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);
      await expectLater(repo.getBudgets(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);
      await expectLater(
        repo.deleteBudget('b-1'),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unexpected database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation "finanzapp_budgets" exploded',
        ),
      ]);
      await expectLater(
        repo.getBudgets(),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_budgets')),
          ),
        ),
      );
    });
  });

  group('budgetRepositoryProvider (supabase flag)', () {
    test('selects SupabaseBudgetRepository', () async {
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
        container.read(budgetRepositoryProvider),
        isA<SupabaseBudgetRepository>(),
      );
    });
  });
}
