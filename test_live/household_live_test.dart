import 'dart:math';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_harness.dart';

/// Live checks of the household slice (membership, periods, settlement,
/// snapshots) against the LOCAL stack with real users.
///
/// Needs `supabase start` + migrations applied through 052
/// (`supabase db reset`) and `--dart-define-from-file=env/local.json`. No
/// privileged fixture is used: households are created through the
/// repositories themselves (request -> accept) and the money through the
/// transaction RPCs, so the whole path is the one the app takes. Fixed dates
/// (May 2026, mid month, so the UTC snapshot window and the Bogota period
/// month agree) keep the figures independent of today. Never part of default
/// `flutter test`.
void main() {
  Future<Object?> failure(Future<dynamic> call) async {
    try {
      await call;
    } catch (e) {
      return e is DataFailure ? e : mapPostgrestError(e);
    }
    return null;
  }

  /// A signed-in user with its repositories.
  Future<_Member> member(LiveUser u) async {
    final accounts = SupabaseAccountRepository(u.client);
    await accounts.createAccount('Caja', 'cash', 'COP', 0);
    final cash = (await accounts.getAccounts()).single.id;
    return _Member(
      user: u,
      cash: cash,
      households: SupabaseHouseholdRepository(u.client),
      periods: SupabasePeriodRepository(u.client),
      snapshots: SupabaseHouseholdSnapshotRepository(u.client),
      txs: SupabaseTransactionRepository(u.client),
    );
  }

  Future<void> addHousehold(
    _Member m,
    String householdId,
    String type,
    double amount,
    String description, {
    int day = 10,
  }) => m.txs.createTransaction(
    accountId: m.cash,
    amount: amount,
    type: type,
    category: type == 'income' ? 'Salario' : 'Comida',
    description: description,
    date: DateTime.utc(2026, 5, day, 12),
    context: 'household',
    householdId: householdId,
  );

  /// Request -> accept through the repositories; returns the household id.
  Future<String> activate(_Member a, _Member b) async {
    await a.households.requestHousehold(b.user.email);
    final id = (await a.households.getMyHousehold())!.id;
    await b.households.acceptHousehold(id);
    return id;
  }

  /// The spec fixture in May 2026: incomes 3,000,000 (A) / 1,000,000 (B),
  /// expenses 400,000 (A) / 600,000 (B).
  Future<void> seedSpecMonth(_Member a, _Member b, String hid) async {
    await addHousehold(a, hid, 'income', 3000000, 'sueldo A');
    await addHousehold(b, hid, 'income', 1000000, 'sueldo B', day: 11);
    await addHousehold(a, hid, 'expense', 400000, 'mercado A', day: 12);
    await addHousehold(b, hid, 'expense', 600000, 'arriendo B', day: 13);
  }

  Future<String> periodIdOfMay(_Member m, String hid) async {
    final periods = await m.periods.getPeriods(hid);
    return periods.singleWhere((p) => p.year == 2026 && p.month == 5).id;
  }

  Future<List<HouseholdItem>> items(_Member m, String hid) async {
    final result = await m.snapshots.getSnapshot(hid, 2026, 5);
    return (result['items'] as List).cast<HouseholdItem>();
  }

  group('Supabase household membership against the local stack', () {
    test('request -> accept is invitee-only; requester denied', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());

      await a.households.requestHousehold(b.user.email);

      final forA = (await a.households.getMyHousehold())!;
      final forB = (await b.households.getMyHousehold())!;
      expect(forA.id, forB.id);
      expect(forA.status, 'pending');
      expect(forA.userAId, a.user.id, reason: 'the requester is user_a');
      expect(forA.userBId, b.user.id);
      expect(forA.userAEmail, a.user.email);
      expect(forA.userBEmail, b.user.email);

      expect(
        await failure(a.households.acceptHousehold(forA.id)),
        isA<ForbiddenFailure>(),
        reason: 'accepted delta: the requester cannot accept',
      );
      expect((await a.households.getMyHousehold())!.status, 'pending');

      await b.households.acceptHousehold(forA.id);

      expect((await a.households.getMyHousehold())!.status, 'active');
      expect((await b.households.getMyHousehold())!.status, 'active');
    });

    test('request validations: unknown, yourself, duplicate', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());

      expect(
        await failure(a.households.requestHousehold('nobody-live@example.com')),
        isA<NotFoundFailure>(),
      );
      expect(
        await failure(a.households.requestHousehold(a.user.email)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(a.households.requestHousehold('  ')),
        isA<ValidationFailure>(),
      );

      await a.households.requestHousehold(b.user.email);

      expect(
        await failure(a.households.requestHousehold(b.user.email)),
        isA<ConflictFailure>(),
        reason: 'accepted delta: no duplicate pending request',
      );
      expect(
        await failure(b.households.requestHousehold(a.user.email)),
        isA<ConflictFailure>(),
        reason: 'in either direction',
      );
    });

    test('a user with no household gets null, not a failure', () async {
      final c = await member(await LiveHarness.signUp());

      expect(await c.households.getMyHousehold(), isNull);
    });

    test('concurrent accepts: exactly one wins, the other conflicts', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      await a.households.requestHousehold(b.user.email);
      final hid = (await a.households.getMyHousehold())!.id;

      final results = await Future.wait([
        failure(b.households.acceptHousehold(hid)),
        failure(b.households.acceptHousehold(hid)),
      ]);

      expect(results.where((r) => r == null), hasLength(1));
      expect(results.whereType<ConflictFailure>(), hasLength(1));
      expect((await a.households.getMyHousehold())!.status, 'active');
    });

    test(
      'leave, invite into the free slot, remove, admin cannot leave',
      () async {
        final a = await member(await LiveHarness.signUp());
        final b = await member(await LiveHarness.signUp());
        final c = await member(await LiveHarness.signUp());
        final d = await member(await LiveHarness.signUp());
        final hid = await activate(a, b);

        expect(
          await failure(a.households.inviteMember(hid, c.user.email)),
          isA<ConflictFailure>(),
          reason: 'the slot is taken by B',
        );
        expect(
          await failure(b.households.inviteMember(hid, c.user.email)),
          isA<ForbiddenFailure>(),
          reason: 'only the admin invites',
        );

        // B leaves (the target is the caller).
        await b.households.removeMember(hid, b.user.id);
        expect(await b.households.getMyHousehold(), isNull);
        expect((await a.households.getMyHousehold())!.userBId, isNull);

        // The admin attaches C directly (kept as before: no consent step).
        await a.households.inviteMember(hid, c.user.email);
        expect((await c.households.getMyHousehold())!.status, 'active');
        expect(await d.households.getMyHousehold(), isNull);

        // A third party cannot remove anybody; the admin cannot leave.
        expect(
          await failure(d.households.removeMember(hid, c.user.id)),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(a.households.removeMember(hid, a.user.id)),
          isA<ValidationFailure>(),
        );

        await a.households.removeMember(hid, c.user.id);
        expect(await c.households.getMyHousehold(), isNull);
      },
    );

    test(
      'only the admin closes; a closed household is gone for both',
      () async {
        final a = await member(await LiveHarness.signUp());
        final b = await member(await LiveHarness.signUp());
        final hid = await activate(a, b);

        expect(
          await failure(
            b.user.client.rpc<dynamic>(
              'fz_close_household',
              params: {'p_household_id': hid},
            ),
          ),
          isA<ForbiddenFailure>(),
        );
        await a.user.client.rpc<dynamic>(
          'fz_close_household',
          params: {'p_household_id': hid},
        );

        expect(await a.households.getMyHousehold(), isNull);
        expect(await b.households.getMyHousehold(), isNull);
        expect(
          await failure(a.periods.getPeriods(hid)),
          isA<ForbiddenFailure>(),
          reason: 'closed households grant no data access',
        );
      },
    );
  });

  group('Supabase periods, settlement and snapshots against the local stack', () {
    test('full lifecycle with the spec numbers', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final hid = await activate(a, b);
      await seedSpecMonth(a, b, hid);

      // The household transactions created the May period; create is
      // idempotent and never duplicates it.
      final pid = await periodIdOfMay(a, hid);
      await a.periods.createPeriod(hid, 2026, 5);
      await b.periods.createPeriod(hid, 2026, 5);
      final periods = await b.periods.getPeriods(hid);
      expect(periods.where((p) => p.month == 5), hasLength(1));
      expect(periods.single.id, pid);
      expect(periods.single.status, 'open');

      // No snapshot yet.
      expect(
        await failure(a.snapshots.getSnapshot(hid, 2026, 5)),
        isA<NotFoundFailure>(),
      );

      // Sync copies the four transactions.
      final snapshotId = await a.snapshots.syncSnapshot(hid, 2026, 5);
      final result = await b.snapshots.getSnapshot(hid, 2026, 5);
      final snapshot = result['snapshot'] as HouseholdSnapshot;
      expect(snapshot.id, snapshotId);
      expect(snapshot.totalIncomeA, 3000000);
      expect(snapshot.totalIncomeB, 1000000);
      expect(snapshot.totalExpenses, 1000000);
      expect(snapshot.balance, 3000000);
      expect(await items(a, hid), hasLength(4));
      expect(
        (await items(a, hid)).map((i) => i.description),
        containsAll(['sueldo A', 'sueldo B', 'mercado A', 'arriendo B']),
      );

      // Preview of the open period: proportional 0.75, A owes 350,000 to B.
      final preview = await a.periods.getSettlement(hid, pid);
      expect(preview.totalAmount, 1000000);
      expect(preview.shareA, 750000);
      expect(preview.shareB, 250000);
      expect(preview.paidByA, 400000);
      expect(preview.paidByB, 600000);
      expect(preview.diffA, -350000);
      expect(preview.diffB, 350000);
      expect(preview.debtorId, a.user.id);
      expect(preview.creditorId, b.user.id);
      expect(preview.balance, 350000);

      // Settle (a toggle): the period freezes with the same numbers.
      await a.periods.executeSettlement(hid, pid);
      expect((await b.periods.getPeriods(hid)).single.status, 'settled');
      final frozen = await b.periods.getSettlement(hid, pid);
      expect(frozen.balance, 350000);
      expect(frozen.debtorId, a.user.id);

      // Edits of a settled period are rejected, reads are not.
      final someItem = (await items(a, hid)).first;
      for (final call in <Future<Object?> Function()>[
        () => a.snapshots.syncSnapshot(hid, 2026, 5),
        () => a.snapshots.clearSnapshot(hid, 2026, 5),
        () => a.snapshots.updateItem(someItem.id, 1, 'x', false),
        () => b.snapshots.deleteItem(someItem.id),
      ]) {
        expect(await failure(call()), isA<PeriodClosedFailure>());
      }
      expect(await items(b, hid), hasLength(4));

      // Reopen (the same toggle, from the other member).
      await b.periods.executeSettlement(hid, pid);
      expect((await a.periods.getPeriods(hid)).single.status, 'open');
      expect((await a.periods.getSettlement(hid, pid)).balance, 350000);

      // Kept as before: an edit changes the settlement numbers but NOT the
      // snapshot totals (the next sync does).
      final expenseA = (await items(
        a,
        hid,
      )).singleWhere((i) => i.description == 'mercado A');
      await a.snapshots.updateItem(expenseA.id, 500000, 'mercado A', false);
      final after = await a.periods.getSettlement(hid, pid);
      expect(after.totalAmount, 1100000);
      expect(after.balance, 325000);
      final stale =
          (await a.snapshots.getSnapshot(hid, 2026, 5))['snapshot']
              as HouseholdSnapshot;
      expect(stale.totalExpenses, 1000000, reason: 'totals stay stale');

      // Kept as before: a deleted item reappears on the next sync; an edited
      // one survives it.
      final rent = (await items(
        a,
        hid,
      )).singleWhere((i) => i.description == 'arriendo B');
      await b.snapshots.deleteItem(rent.id);
      expect(await items(a, hid), hasLength(3));
      await a.snapshots.syncSnapshot(hid, 2026, 5);
      final resynced = await items(a, hid);
      expect(resynced, hasLength(4));
      expect(
        resynced.singleWhere((i) => i.description == 'mercado A').amount,
        500000,
      );

      // Clear empties the snapshot but keeps it.
      await a.snapshots.clearSnapshot(hid, 2026, 5);
      expect(await items(a, hid), isEmpty);
      final cleared =
          (await a.snapshots.getSnapshot(hid, 2026, 5))['snapshot']
              as HouseholdSnapshot;
      expect(cleared.status, 'open');
      expect(cleared.totalExpenses, 0);

      // A removes B: B loses access to everything; A keeps it.
      await a.households.removeMember(hid, b.user.id);
      expect(await b.households.getMyHousehold(), isNull);
      expect(
        await failure(b.snapshots.getSnapshot(hid, 2026, 5)),
        isA<ForbiddenFailure>(),
      );
      expect(await failure(b.periods.getPeriods(hid)), isA<ForbiddenFailure>());
      expect(
        await failure(b.periods.getSettlement(hid, pid)),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(b.snapshots.updateItem(expenseA.id, 1, 'x', false)),
        isA<ForbiddenFailure>(),
      );
      expect(await a.periods.getPeriods(hid), hasLength(1));

      // Close.
      await a.user.client.rpc<dynamic>(
        'fz_close_household',
        params: {'p_household_id': hid},
      );
      expect(await a.households.getMyHousehold(), isNull);
    });

    test(
      'settlement splits: equal items and zero total are balanced',
      () async {
        final a = await member(await LiveHarness.signUp());
        final b = await member(await LiveHarness.signUp());
        final hid = await activate(a, b);
        await addHousehold(a, hid, 'expense', 100, 'a paga');
        await addHousehold(b, hid, 'expense', 100, 'b paga', day: 11);
        final pid = await periodIdOfMay(a, hid);
        await a.snapshots.syncSnapshot(hid, 2026, 5);

        final s = await a.periods.getSettlement(hid, pid);

        expect(s.totalAmount, 200);
        expect(s.shareA, 100);
        expect(s.shareB, 100);
        expect(s.balance, 0);
        expect(s.debtorId, '');
        expect(s.creditorId, '');
      },
    );

    test('concurrent toggles serialize: settle then reopen', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final hid = await activate(a, b);
      await seedSpecMonth(a, b, hid);
      final pid = await periodIdOfMay(a, hid);
      await a.snapshots.syncSnapshot(hid, 2026, 5);

      final results = await Future.wait([
        failure(a.periods.executeSettlement(hid, pid)),
        failure(b.periods.executeSettlement(hid, pid)),
      ]);

      expect(results, [null, null], reason: 'both toggles succeed in turn');
      expect(
        (await a.periods.getPeriods(hid)).single.status,
        'open',
        reason: 'settled by the first, reopened by the second',
      );
    });

    test('parallel period creation yields one period', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final hid = await activate(a, b);

      await Future.wait([
        for (var i = 0; i < 6; i++)
          (i.isEven ? a : b).periods.createPeriod(hid, 2027, 3),
      ]);

      final periods = await a.periods.getPeriods(hid);
      expect(
        periods.where((p) => p.year == 2027 && p.month == 3),
        hasLength(1),
      );
    });

    test('validation: month, year and amount ranges', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final hid = await activate(a, b);
      await seedSpecMonth(a, b, hid);
      await a.snapshots.syncSnapshot(hid, 2026, 5);
      final item = (await items(a, hid)).first;

      expect(
        await failure(a.periods.createPeriod(hid, 2026, 13)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(a.periods.createPeriod(hid, 1800, 5)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(a.snapshots.syncSnapshot(hid, 2026, 0)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(a.snapshots.updateItem(item.id, 0, 'x', false)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(a.snapshots.updateItem(item.id, -5, 'x', false)),
        isA<ValidationFailure>(),
      );
    });

    test('outsider, pending invitee and anon are denied everywhere', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final c = await member(await LiveHarness.signUp()); // outsider
      final e = await member(await LiveHarness.signUp());
      final d = await member(await LiveHarness.signUp()); // pending invitee
      final hid = await activate(a, b);
      await seedSpecMonth(a, b, hid);
      final pid = await periodIdOfMay(a, hid);
      await a.snapshots.syncSnapshot(hid, 2026, 5);
      final item = (await items(a, hid)).first;

      // D has a PENDING household with E, but no access to A and B's one.
      await e.households.requestHousehold(d.user.email);
      final pendingId = (await d.households.getMyHousehold())!.id;
      expect((await d.households.getMyHousehold())!.status, 'pending');

      for (final who in [c, d]) {
        for (final call in <Future<Object?> Function()>[
          () => who.periods.getPeriods(hid),
          () => who.periods.createPeriod(hid, 2026, 5),
          () => who.periods.getSettlement(hid, pid),
          () => who.periods.executeSettlement(hid, pid),
          () => who.snapshots.getSnapshot(hid, 2026, 5),
          () => who.snapshots.syncSnapshot(hid, 2026, 5),
          () => who.snapshots.clearSnapshot(hid, 2026, 5),
          () => who.snapshots.updateItem(item.id, 5, 'x', false),
          () => who.snapshots.deleteItem(item.id),
          () => who.households.acceptHousehold(hid),
          () => who.households.removeMember(hid, a.user.id),
        ]) {
          expect(await failure(call()), isA<ForbiddenFailure>());
        }
      }
      // A pending household grants no period or snapshot access to anybody.
      expect(
        await failure(d.periods.getPeriods(pendingId)),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(e.snapshots.getSnapshot(pendingId, 2026, 5)),
        isA<ForbiddenFailure>(),
      );

      // Nothing changed for the real members.
      expect(await items(b, hid), hasLength(4));
      expect((await a.periods.getPeriods(hid)).single.status, 'open');

      // Anon cannot call any household rpc.
      final anon = LiveHarness.anonClient();
      for (final call in <(String, Map<String, dynamic>)>[
        ('fz_get_my_household', {}),
        ('fz_request_household', {'p_email': a.user.email}),
        ('fz_accept_household', {'p_household_id': hid}),
        ('fz_list_periods', {'p_household_id': hid}),
        (
          'fz_create_period',
          {'p_household_id': hid, 'p_year': 2026, 'p_month': 5},
        ),
        ('fz_get_settlement', {'p_period_id': pid}),
        ('fz_toggle_settlement', {'p_period_id': pid}),
        (
          'fz_get_household_snapshot',
          {'p_household_id': hid, 'p_year': 2026, 'p_month': 5},
        ),
        ('fz_delete_household_item', {'p_item_id': item.id}),
      ]) {
        expect(
          await failure(anon.rpc<dynamic>(call.$1, params: call.$2)),
          isA<ForbiddenFailure>(),
          reason: call.$1,
        );
      }
    });

    test(
      'direct table access: members read, outsiders see nothing, nobody writes',
      () async {
        final a = await member(await LiveHarness.signUp());
        final b = await member(await LiveHarness.signUp());
        final c = await member(await LiveHarness.signUp());
        final hid = await activate(a, b);
        await seedSpecMonth(a, b, hid);
        final pid = await periodIdOfMay(a, hid);
        await a.snapshots.syncSnapshot(hid, 2026, 5);
        await a.periods.executeSettlement(hid, pid);

        // Active members read periods, settlements, snapshots and items.
        for (final m in [a, b]) {
          final c1 = m.user.client;
          expect(await c1.from('finanzapp_periods').select('id'), hasLength(1));
          expect(
            await c1.from('finanzapp_settlements').select('id'),
            hasLength(1),
          );
          expect(
            await c1.from('finanzapp_household_snapshots').select('id'),
            hasLength(1),
          );
          expect(
            await c1.from('finanzapp_household_items').select('id'),
            hasLength(4),
          );
          expect(
            await c1.from('finanzapp_households').select('id'),
            hasLength(1),
          );
        }
        // The outsider sees none of it.
        final cc = c.user.client;
        expect(await cc.from('finanzapp_periods').select('id'), isEmpty);
        expect(await cc.from('finanzapp_settlements').select('id'), isEmpty);
        expect(
          await cc.from('finanzapp_household_snapshots').select('id'),
          isEmpty,
        );
        expect(
          await cc.from('finanzapp_household_items').select('id'),
          isEmpty,
        );
        expect(await cc.from('finanzapp_households').select('id'), isEmpty);

        // Nobody can write directly, not even a member.
        expect(
          await failure(
            a.user.client
                .from('finanzapp_periods')
                .update({'status': 'open'})
                .eq('id', pid),
          ),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(
            a.user.client
                .from('finanzapp_households')
                .update({'status': 'closed'})
                .eq('id', hid),
          ),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(
            a.user.client
                .from('finanzapp_household_items')
                .delete()
                .eq('snapshot_id', '00000000-0000-0000-0000-000000000000'),
          ),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(
            a.user.client.from('finanzapp_settlements').insert({
              'period_id': pid,
            }),
          ),
          isA<ForbiddenFailure>(),
        );
        expect((await a.periods.getPeriods(hid)).single.status, 'settled');
      },
    );

    test('a random soak of sync / edit / toggle never deadlocks', () async {
      final a = await member(await LiveHarness.signUp());
      final b = await member(await LiveHarness.signUp());
      final hid = await activate(a, b);
      await seedSpecMonth(a, b, hid);
      final pid = await periodIdOfMay(a, hid);
      await a.snapshots.syncSnapshot(hid, 2026, 5);
      final item = (await items(a, hid)).first;
      final random = Random(7);

      Future<void> op(_Member m) async {
        switch (random.nextInt(4)) {
          case 0:
            await m.snapshots.syncSnapshot(hid, 2026, 5);
          case 1:
            await m.snapshots.updateItem(
              item.id,
              (10 + random.nextInt(90)).toDouble(),
              'soak',
              false,
            );
          case 2:
            await m.periods.executeSettlement(hid, pid);
          default:
            await m.snapshots.getSnapshot(hid, 2026, 5);
        }
      }

      final outcomes = await Future.wait([
        for (var i = 0; i < 24; i++) failure(op(i.isEven ? a : b)),
      ]);

      // Only the expected business failures are allowed (settled period).
      for (final o in outcomes) {
        expect(o == null || o is PeriodClosedFailure, isTrue, reason: '$o');
      }
    });
  }, skip: LiveHarness.skipReason);
}

class _Member {
  _Member({
    required this.user,
    required this.cash,
    required this.households,
    required this.periods,
    required this.snapshots,
    required this.txs,
  });

  final LiveUser user;
  final String cash;
  final SupabaseHouseholdRepository households;
  final SupabasePeriodRepository periods;
  final SupabaseHouseholdSnapshotRepository snapshots;
  final SupabaseTransactionRepository txs;
}
