import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/auth/data/supabase_user_repository.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> _row({String fullName = 'Ana'}) => {
  'id': _uid,
  'email': 'ana@test.dev',
  'full_name': fullName,
  'created_at': '2026-01-01T00:00:00+00:00',
};

Future<(FakeSupabaseHttp, SupabaseUserRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseUserRepository(fake.client));
}

void main() {
  group('SupabaseUserRepository.getMe', () {
    test('selects the profile columns filtered by the session user', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row()]),
      ]);

      final profile = await repo.getMe();

      expect(fake.lastRequest.method, 'GET');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_users');
      expect(fake.lastRequest.query['select'], 'id,email,full_name,created_at');
      expect(fake.lastRequest.query['id'], 'eq.$_uid');
      expect(profile.id, _uid);
      expect(profile.email, 'ana@test.dev');
      expect(profile.fullName, 'Ana');
      expect(profile.createdAt, DateTime.utc(2026, 1, 1));
    });

    test('parses another row to prove nothing is hardcoded', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json([_row(fullName: 'Beto')]),
      ]);

      expect((await repo.getMe()).fullName, 'Beto');
    });

    test('no row for the user is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(repo.getMe(), throwsA(isA<NotFoundFailure>()));
    });

    test('no session fails as Unauthenticated without a request', () async {
      final fake = FakeSupabaseHttp()..enqueue(FakeResponse.json([_row()]));
      final repo = SupabaseUserRepository(fake.client);

      await expectLater(repo.getMe(), throwsA(isA<UnauthenticatedFailure>()));
      expect(fake.requests, isEmpty);
    });

    test(
      'an expired JWT signs the user out and surfaces the failure',
      () async {
        final (fake, repo) = await _signedIn([
          FakeResponse.error(401, code: 'PGRST301', message: 'JWT expired'),
        ]);

        await expectLater(repo.getMe(), throwsA(isA<UnauthenticatedFailure>()));
        expect(fake.client.auth.currentSession, isNull);
      },
    );

    test('transport errors map to NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      expect(repo.getMe(), throwsA(isA<NetworkFailure>()));
    });

    test('unexpected database errors never expose SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_users broke',
        ),
      ]);

      await expectLater(
        repo.getMe(),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_users')),
          ),
        ),
      );
    });
  });

  group('SupabaseUserRepository.updateProfile', () {
    test('patches only full_name, scoped to the session user', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(fullName: 'Ana Maria')]),
      ]);

      await repo.updateProfile(fullName: 'Ana Maria');

      expect(fake.lastRequest.method, 'PATCH');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_users');
      expect(fake.lastRequest.query['id'], 'eq.$_uid');
      expect(fake.lastRequest.json, {'full_name': 'Ana Maria'});
    });

    test('zero affected rows (RLS) is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(
        repo.updateProfile(fullName: 'x'),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test('permission errors map to ForbiddenFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(403, code: '42501', message: 'permission denied'),
      ]);

      expect(
        repo.updateProfile(fullName: 'x'),
        throwsA(isA<ForbiddenFailure>()),
      );
    });

    test('no session fails as Unauthenticated without a request', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseUserRepository(fake.client);

      await expectLater(
        repo.updateProfile(fullName: 'x'),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseUserRepository.ensureProvisioned', () {
    test('calls the fz_ensure_current_user rpc without a user id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.ensureProvisioned();

      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_ensure_current_user');
      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.body.toString(), isNot(contains(_uid)));
    });

    test('FZ409 (email owned by another profile) is ConflictFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(409, code: 'FZ409', message: 'Correo en uso'),
      ]);

      await expectLater(
        repo.ensureProvisioned(),
        throwsA(
          isA<ConflictFailure>().having(
            (f) => f.message,
            'message',
            'Correo en uso',
          ),
        ),
      );
    });
  });

  group('userRepositoryProvider', () {
    test('supabase flag selects SupabaseUserRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(all: '', byKey: {RepoKey.user: 'supabase'}),
          ),
        ],
      );
      addTearDown(container.dispose);

      final UserRepository repo = container.read(userRepositoryProvider);

      expect(repo, isA<SupabaseUserRepository>());
    });
  });
}
