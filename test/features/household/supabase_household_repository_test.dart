import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/household/data/household_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _hid = '22222222-2222-2222-2222-222222222222';
const _other = '33333333-3333-3333-3333-333333333333';

/// The `fz_get_my_household` / `fz_request_household` answer.
Map<String, dynamic> _household({
  String status = 'pending',
  String? userB = _other,
  String? userBEmail = 'b@test.dev',
}) => {
  'id': _hid,
  'user_a_id': _uid,
  'user_b_id': userB,
  'user_a_email': 'a@test.dev',
  'user_b_email': userBEmail,
  'status': status,
  'created_at': '2026-10-14T12:00:00.123456+00:00',
};

Future<(FakeSupabaseHttp, SupabaseHouseholdRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseHouseholdRepository(fake.client));
}

void main() {
  group('SupabaseHouseholdRepository.getMyHousehold', () {
    test('calls fz_get_my_household with no arguments', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_household())]);

      await repo.getMyHousehold();

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_get_my_household');
      expect(fake.lastRequest.body, anyOf(isNull, isEmpty));
    });

    test('feeds the payload to Household.fromJson', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(_household())]);

      final h = (await repo.getMyHousehold())!;

      expect(h.id, _hid);
      expect(h.userAId, _uid);
      expect(h.userBId, _other);
      expect(h.userAEmail, 'a@test.dev');
      expect(h.userBEmail, 'b@test.dev');
      expect(h.status, 'pending');
      expect(h.createdAt, DateTime.utc(2026, 10, 14, 12, 0, 0, 123, 456));
    });

    test('an empty invitee slot maps to null', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json(
          _household(status: 'active', userB: null, userBEmail: null),
        ),
      ]);

      final h = (await repo.getMyHousehold())!;

      expect(h.userBId, isNull);
      expect(h.userBEmail, isNull);
    });

    test('SQL null (no household) is null, never a failure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(null)]);

      expect(await repo.getMyHousehold(), isNull);
    });

    test('without a session it is Unauthenticated and sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseHouseholdRepository(fake.client);

      await expectLater(
        repo.getMyHousehold(),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseHouseholdRepository mutations', () {
    test('requestHousehold sends only p_email', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_household())]);

      await repo.requestHousehold('b@test.dev');

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_request_household');
      expect(fake.lastRequest.json, {'p_email': 'b@test.dev'});
    });

    test('acceptHousehold sends only p_household_id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.acceptHousehold(_hid);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_accept_household');
      expect(fake.lastRequest.json, {'p_household_id': _hid});
    });

    test('inviteMember sends the household and the email', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.inviteMember(_hid, 'c@test.dev');

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_invite_household_member');
      expect(fake.lastRequest.json, {
        'p_household_id': _hid,
        'p_email': 'c@test.dev',
      });
    });

    test('removeMember sends the TARGET member id, never the caller', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.removeMember(_hid, _other);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_remove_household_member');
      expect(fake.lastRequest.json, {
        'p_household_id': _hid,
        'p_member_id': _other,
      });
    });

    test('every mutation without a session sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseHouseholdRepository(fake.client);

      for (final call in <Future<void> Function()>[
        () => repo.requestHousehold('b@test.dev'),
        () => repo.acceptHousehold(_hid),
        () => repo.inviteMember(_hid, 'c@test.dev'),
        () => repo.removeMember(_hid, _other),
      ]) {
        await expectLater(call(), throwsA(isA<UnauthenticatedFailure>()));
      }
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseHouseholdRepository error mapping', () {
    test(
      'FZ400 (blank email / yourself / admin leaving) is Validation',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            400,
            code: 'FZ400',
            message: 'No puedes invitarte a ti mismo',
          ),
        ]);

        await expectLater(
          repo.requestHousehold('a@test.dev'),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.message,
              'message',
              'No puedes invitarte a ti mismo',
            ),
          ),
        );
      },
    );

    test('FZ403 (not the invitee) is Forbidden with the SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          403,
          code: 'FZ403',
          message: 'Solo la persona invitada puede aceptar',
        ),
      ]);

      await expectLater(
        repo.acceptHousehold(_hid),
        throwsA(
          isA<ForbiddenFailure>().having(
            (f) => f.message,
            'message',
            'Solo la persona invitada puede aceptar',
          ),
        ),
      );
    });

    test('FZ404 (unknown email) is NotFound', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'No existe un usuario con ese correo',
        ),
      ]);

      await expectLater(
        repo.requestHousehold('nobody@test.dev'),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test('FZ409 (already in an active household) is Conflict', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          409,
          code: 'FZ409',
          message: 'Ya perteneces a un hogar activo',
        ),
      ]);

      await expectLater(
        repo.acceptHousehold(_hid),
        throwsA(
          isA<ConflictFailure>().having(
            (f) => f.message,
            'message',
            'Ya perteneces a un hogar activo',
          ),
        ),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.getMyHousehold(),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(repo.getMyHousehold(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.removeMember(_hid, _other),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_households exploded',
        ),
      ]);

      await expectLater(
        repo.getMyHousehold(),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_households')),
          ),
        ),
      );
    });

    test(
      'a malformed payload is a DataFailure, not a raw cast error',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json({'id': _hid}),
          FakeResponse.json(<Object?>[]),
        ]);

        await expectLater(repo.getMyHousehold(), throwsA(isA<DataFailure>()));
        await expectLater(repo.getMyHousehold(), throwsA(isA<DataFailure>()));
      },
    );
  });

  group('householdRepositoryProvider', () {
    test('supabase flag selects SupabaseHouseholdRepository', () {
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

      final HouseholdRepository repo = container.read(
        householdRepositoryProvider,
      );

      expect(repo, isA<SupabaseHouseholdRepository>());
    });
  });
}
