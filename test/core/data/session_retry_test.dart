import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/session_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int refreshCalls;
  late int signOutCalls;
  late Future<void> Function() refresh;

  Future<void> signOut() async => signOutCalls++;

  setUp(() {
    refreshCalls = 0;
    signOutCalls = 0;
    refresh = () async => refreshCalls++;
  });

  Future<T> run<T>(Future<T> Function() action) =>
      withSessionRetry(action, refresh: () => refresh(), signOut: signOut);

  test(
    'returns the result without refreshing when the call succeeds',
    () async {
      final result = await run(() async => 42);
      expect(result, 42);
      expect(refreshCalls, 0);
      expect(signOutCalls, 0);
    },
  );

  test('refreshes once and retries once on UnauthenticatedFailure', () async {
    var calls = 0;
    final result = await run(() async {
      calls++;
      if (calls == 1) throw const UnauthenticatedFailure('expired');
      return 'ok';
    });
    expect(result, 'ok');
    expect(calls, 2);
    expect(refreshCalls, 1);
    expect(signOutCalls, 0);
  });

  test('does not loop: a second unauthenticated failure is surfaced', () async {
    var calls = 0;
    await expectLater(
      run(() async {
        calls++;
        throw const UnauthenticatedFailure('expired');
      }),
      throwsA(isA<UnauthenticatedFailure>()),
    );
    expect(calls, 2);
    expect(refreshCalls, 1);
  });

  test('signs out and surfaces the failure when refresh fails', () async {
    refresh = () async => throw StateError('refresh token revoked');
    var calls = 0;
    await expectLater(
      run(() async {
        calls++;
        throw const UnauthenticatedFailure('expired');
      }),
      throwsA(isA<UnauthenticatedFailure>()),
    );
    expect(calls, 1);
    expect(signOutCalls, 1);
  });

  test('a failing sign out does not mask the original failure', () async {
    refresh = () async => throw StateError('revoked');
    await expectLater(
      withSessionRetry<void>(
        () async => throw const UnauthenticatedFailure('expired'),
        refresh: () => refresh(),
        signOut: () async => throw StateError('signOut failed'),
      ),
      throwsA(isA<UnauthenticatedFailure>()),
    );
  });

  test('other failures pass through without refreshing', () async {
    await expectLater(
      run(() async => throw const ForbiddenFailure('nope')),
      throwsA(isA<ForbiddenFailure>()),
    );
    expect(refreshCalls, 0);
    expect(signOutCalls, 0);
  });

  test('non-DataFailure errors pass through untouched', () async {
    await expectLater(
      run(() async => throw StateError('bug')),
      throwsA(isA<StateError>()),
    );
    expect(refreshCalls, 0);
  });
}
