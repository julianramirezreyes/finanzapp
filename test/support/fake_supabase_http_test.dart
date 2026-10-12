import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_supabase_http.dart';

void main() {
  group('FakeSupabaseHttp', () {
    test('captures method, path, query and headers of a select', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json([]));

      await fake.client
          .from('finanzapp_accounts')
          .select('id,name')
          .eq('id', 'acc-1')
          .order('name', ascending: true);

      final request = fake.lastRequest;
      expect(request.method, 'GET');
      expect(request.path, '/rest/v1/finanzapp_accounts');
      expect(request.query['select'], 'id,name');
      expect(request.query['id'], 'eq.acc-1');
      expect(request.query['order'], 'name.asc.nullslast');
      expect(request.headers['apikey'], isNotEmpty);
    });

    test('returns the canned JSON payload', () async {
      final fake = FakeSupabaseHttp()
        ..enqueue(
          FakeResponse.json([
            {'id': 'acc-1'},
          ]),
        );

      final rows = await fake.client.from('finanzapp_accounts').select();

      expect(rows, [
        {'id': 'acc-1'},
      ]);
    });

    test('captures the decoded JSON body of an insert', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json([]));

      await fake.client.from('finanzapp_accounts').insert({'name': 'Caja'});

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.json, {'name': 'Caja'});
    });

    test('captures an rpc call with its params', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json({'ok': true}));

      final result = await fake.client.rpc(
        'fz_delete_account',
        params: {'p_account_id': 'acc-1'},
      );

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_account');
      expect(fake.lastRequest.json, {'p_account_id': 'acc-1'});
      expect(result, {'ok': true});
    });

    test('signInAs installs a session and sends its bearer token', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json([]));

      await fake.signInAs('user-42');
      await fake.client.from('t').select();

      expect(fake.client.auth.currentUser?.id, 'user-42');
      expect(
        fake.lastRequest.headers['Authorization'],
        'Bearer fake-access-token',
      );
    });

    test('without signInAs there is no session and the anon key is used', () {
      final fake = FakeSupabaseHttp();

      expect(fake.client.auth.currentUser, isNull);
    });

    test('serves queued responses in order, then repeats the last', () async {
      final fake = FakeSupabaseHttp()
        ..enqueue(
          FakeResponse.json([
            {'n': 1},
          ]),
        )
        ..enqueue(
          FakeResponse.json([
            {'n': 2},
          ]),
        );

      final a = await fake.client.from('t').select();
      final b = await fake.client.from('t').select();
      final c = await fake.client.from('t').select();

      expect(
        [a, b, c],
        [
          [
            {'n': 1},
          ],
          [
            {'n': 2},
          ],
          [
            {'n': 2},
          ],
        ],
      );
      expect(fake.requests, hasLength(3));
    });

    test(
      'FZ409 error body surfaces as PostgrestException -> Conflict',
      () async {
        final fake = FakeSupabaseHttp()
          ..enqueue(
            FakeResponse.error(
              409,
              code: 'FZ409',
              message: 'Los datos cambiaron',
            ),
          );

        Object? caught;
        try {
          await fake.client.rpc('fz_reorder_budgets');
        } catch (e) {
          caught = e;
        }

        expect(caught, isA<PostgrestException>());
        expect((caught! as PostgrestException).code, 'FZ409');
        final failure = mapPostgrestError(caught);
        expect(failure, isA<ConflictFailure>());
        expect(failure.message, 'Los datos cambiaron');
      },
    );

    test('transport failure maps to NetworkFailure', () async {
      final fake = FakeSupabaseHttp()
        ..enqueue(FakeResponse.transportError(http.ClientException('down')));

      Object? caught;
      try {
        await fake.client.from('t').select();
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<http.ClientException>());
      expect(mapPostgrestError(caught!), isA<NetworkFailure>());
    });

    test('fails loudly when no response was queued', () async {
      final fake = FakeSupabaseHttp();

      expect(() => fake.client.from('t').select(), throwsA(isA<StateError>()));
    });
  });
}
