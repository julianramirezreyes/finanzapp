import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/features/auth/data/http_user_repository.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fakes/fake_user_repository.dart';

class _FixedDioNotifier extends DioClientNotifier {
  _FixedDioNotifier(this._dio);
  final Dio _dio;
  @override
  Dio build() => _dio;
}

ProviderContainer _container({DataSourceFlags? flags}) {
  final adapter = FakeDioAdapter(statusCode: 200, responseJson: {});
  final container = ProviderContainer(
    overrides: [
      dioProvider.overrideWith(() => _FixedDioNotifier(buildFakeDio(adapter))),
      if (flags != null) dataSourceFlagsProvider.overrideWithValue(flags),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('FZ_DS_USER=http selects the Http user implementation', () {
    final UserRepository repo = _container(
      flags: DataSourceFlags.resolve(all: '', byKey: {RepoKey.user: 'http'}),
    ).read(userRepositoryProvider);
    expect(repo, isA<HttpUserRepository>());
  });

  test('the fake implements the interface without a transport', () async {
    final UserRepository repo = FakeUserRepository();
    expect((await repo.getMe()).id, 'user-1');
  });

  group('HttpUserRepository', () {
    test('getMe issues GET /users/me and parses the profile', () async {
      final adapter = FakeDioAdapter(
        statusCode: 200,
        responseJson: {
          'id': 'u-7',
          'email': 'ana@test.dev',
          'full_name': 'Ana',
          'created_at': '2026-01-01T00:00:00Z',
        },
      );
      final repo = HttpUserRepository(buildFakeDio(adapter));

      final UserProfile profile = await repo.getMe();

      expect(adapter.lastRequest.method, 'GET');
      expect(adapter.lastRequest.path, '/users/me');
      expect(profile.id, 'u-7');
      expect(profile.email, 'ana@test.dev');
      expect(profile.fullName, 'Ana');
    });

    test('getMe tolerates a minimal payload (only id)', () async {
      final adapter = FakeDioAdapter(
        statusCode: 200,
        responseJson: {'id': 'u-1'},
      );
      final profile = await HttpUserRepository(buildFakeDio(adapter)).getMe();
      expect(profile.id, 'u-1');
      expect(profile.fullName, '');
    });

    test('getMe wraps transport failures', () async {
      final adapter = FakeDioAdapter(statusCode: 404, responseText: 'unsynced');
      expect(
        HttpUserRepository(buildFakeDio(adapter)).getMe(),
        throwsException,
      );
    });

    test('ensureProvisioned is a no-op: Go provisions on every call', () async {
      final adapter = FakeDioAdapter(statusCode: 200);
      await HttpUserRepository(buildFakeDio(adapter)).ensureProvisioned();
      expect(adapter.requests, isEmpty);
    });

    test('updateProfile issues PUT /users/me with full_name', () async {
      final adapter = FakeDioAdapter(statusCode: 200);
      await HttpUserRepository(
        buildFakeDio(adapter),
      ).updateProfile(fullName: 'Ana Maria');
      expect(adapter.lastRequest.method, 'PUT');
      expect(adapter.lastRequest.path, '/users/me');
      expect(adapter.lastRequest.json, {'full_name': 'Ana Maria'});
    });
  });
}
