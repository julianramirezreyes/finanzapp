import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/features/dashboard/data/dashboard_provider.dart';
import 'package:finanzapp_v2/features/splash/domain/splash_state.dart';
import 'package:finanzapp_v2/features/splash/presentation/splash_health_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

DashboardData _data() => DashboardData(
  totalBalance: 0,
  yearlyIncome: 0,
  yearlyExpense: 0,
  accounts: const [],
  pocketsTotals: const {},
  pocketsCounts: const {},
);

/// Any use of the Go backend client fails the test: the splash must not touch it.
class _ForbiddenDioNotifier extends DioClientNotifier {
  @override
  Dio build() => throw StateError('splash must not use the Go backend client');
}

ProviderContainer _container({
  required bool hasSession,
  required Future<DashboardData> Function() dashboard,
  List<int>? dashboardCalls,
}) {
  final container = ProviderContainer(
    overrides: [
      dioProvider.overrideWith(_ForbiddenDioNotifier.new),
      splashHasSessionProvider.overrideWithValue(hasSession),
      dashboardProvider.overrideWith((ref) {
        dashboardCalls?.add(1);
        return dashboard();
      }),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('without a session it is ready without loading the dashboard', () {
    fakeAsync((async) {
      final calls = <int>[];
      final container = _container(
        hasSession: false,
        dashboard: () async => _data(),
        dashboardCalls: calls,
      );
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));

      expect(container.read(splashHealthProvider), SplashState.ready);
      expect(calls, isEmpty);
    });
  });

  test('with a session it preloads the dashboard, then is ready', () {
    fakeAsync((async) {
      final calls = <int>[];
      final completer = Completer<DashboardData>();
      final container = _container(
        hasSession: true,
        dashboard: () => completer.future,
        dashboardCalls: calls,
      );
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.flushMicrotasks();
      expect(container.read(splashHealthProvider), SplashState.connecting);
      expect(calls, hasLength(1));

      completer.complete(_data());
      async.flushMicrotasks();
      expect(container.read(splashHealthProvider), SplashState.ready);
    });
  });

  test('a failing dashboard preload still lets the app in', () {
    fakeAsync((async) {
      final container = _container(
        hasSession: true,
        dashboard: () async => throw Exception('network down'),
      );
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.flushMicrotasks();

      expect(container.read(splashHealthProvider), SplashState.ready);
    });
  });

  test('a hanging dashboard preload gives up after the cap', () {
    fakeAsync((async) {
      final container = _container(
        hasSession: true,
        dashboard: () => Completer<DashboardData>().future,
      );
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.elapse(kPreloadTimeout - const Duration(seconds: 1));
      expect(container.read(splashHealthProvider), SplashState.connecting);

      async.elapse(const Duration(seconds: 2));
      expect(container.read(splashHealthProvider), SplashState.ready);
    });
  });

  test('a successful preload stays cached for the home, then is released', () {
    fakeAsync((async) {
      var builds = 0;
      final container = ProviderContainer(
        overrides: [
          dioProvider.overrideWith(_ForbiddenDioNotifier.new),
          splashHasSessionProvider.overrideWithValue(true),
          dashboardProvider.overrideWith((ref) async {
            builds++;
            return _data();
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.flushMicrotasks();
      expect(container.read(splashHealthProvider), SplashState.ready);
      expect(builds, 1);

      // The home reads the same provider right after the splash: no reload.
      container.read(dashboardProvider.future);
      async.flushMicrotasks();
      expect(builds, 1);

      async.elapse(kPreloadKeepAlive + const Duration(seconds: 1));
      async.flushMicrotasks();
      container.read(dashboardProvider.future);
      async.flushMicrotasks();
      expect(builds, 2);
    });
  });

  test('a failed preload is not cached: the home retries', () {
    fakeAsync((async) {
      var builds = 0;
      final container = ProviderContainer(
        overrides: [
          dioProvider.overrideWith(_ForbiddenDioNotifier.new),
          splashHasSessionProvider.overrideWithValue(true),
          dashboardProvider.overrideWith((ref) async {
            builds++;
            throw Exception('network down');
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(splashHealthProvider, (_, _) {});

      container.read(splashHealthProvider.notifier).startPolling();
      async.flushMicrotasks();
      expect(container.read(splashHealthProvider), SplashState.ready);

      // The home screen mounts after the splash exit animation.
      async.elapse(const Duration(milliseconds: 500));
      container.read(dashboardProvider.future).ignore();
      async.flushMicrotasks();
      expect(builds, 2);
    });
  });
}
