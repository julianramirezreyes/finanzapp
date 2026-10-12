import 'dart:async';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/fakes/fake_user_repository.dart';

Session _session() => Session(
  accessToken: 'token',
  tokenType: 'bearer',
  user: const User(
    id: 'user-1',
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    createdAt: '2026-01-01T00:00:00Z',
  ),
);

class _Harness {
  _Harness({DataSource source = DataSource.supabase, Object? error}) {
    repo = FakeUserRepository(error: error);
    container = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith((ref) => events.stream),
        userRepositoryProvider.overrideWithValue(repo),
        dataSourceFlagsProvider.overrideWithValue(
          DataSourceFlags.resolve(
            all: '',
            byKey: {
              RepoKey.user: source == DataSource.supabase ? 'supabase' : 'http',
            },
          ),
        ),
      ],
    );
    // Prime the listener the way main.dart does.
    container.read(userProvisioningProvider);
    container.listen(authStateProvider, (_, _) {});
  }

  final events = StreamController<AuthState>.broadcast(sync: true);
  late final FakeUserRepository repo;
  late final ProviderContainer container;

  Future<void> emit(AuthChangeEvent event, {Session? session}) async {
    events.add(AuthState(event, session));
    await Future<void>.delayed(Duration.zero);
  }

  void dispose() {
    container.dispose();
    events.close();
  }
}

void main() {
  late _Harness harness;

  tearDown(() => harness.dispose());

  test('signedIn provisions the user once when the flag is supabase', () async {
    harness = _Harness();

    await harness.emit(AuthChangeEvent.signedIn, session: _session());

    expect(harness.repo.provisionCalls, 1);
  });

  test('a second sign-in provisions again (once per sign-in)', () async {
    harness = _Harness();

    await harness.emit(AuthChangeEvent.signedIn, session: _session());
    await harness.emit(AuthChangeEvent.signedOut);
    await harness.emit(AuthChangeEvent.signedIn, session: _session());

    expect(harness.repo.provisionCalls, 2);
  });

  test('a persisted session restored at startup is provisioned', () async {
    harness = _Harness();

    await harness.emit(AuthChangeEvent.initialSession, session: _session());

    expect(harness.repo.provisionCalls, 1);
  });

  test('startup without a session does nothing', () async {
    harness = _Harness();

    await harness.emit(AuthChangeEvent.initialSession);

    expect(harness.repo.provisionCalls, 0);
  });

  test('token refresh and sign-out do not provision', () async {
    harness = _Harness();

    await harness.emit(AuthChangeEvent.tokenRefreshed, session: _session());
    await harness.emit(AuthChangeEvent.userUpdated, session: _session());
    await harness.emit(AuthChangeEvent.signedOut);

    expect(harness.repo.provisionCalls, 0);
  });

  test('with the http flag nothing changes: no provisioning call', () async {
    harness = _Harness(source: DataSource.http);

    await harness.emit(AuthChangeEvent.signedIn, session: _session());

    expect(harness.repo.provisionCalls, 0);
  });

  test(
    'a failing ensure never breaks sign-in and later ones still run',
    () async {
      harness = _Harness(error: const ConflictFailure('Correo en uso'));

      await harness.emit(AuthChangeEvent.signedIn, session: _session());
      await harness.emit(AuthChangeEvent.signedIn, session: _session());

      expect(harness.repo.provisionCalls, 2);
    },
  );
}
