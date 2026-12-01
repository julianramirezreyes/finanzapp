import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:finanzapp_v2/features/dashboard/data/dashboard_provider.dart';
import 'package:finanzapp_v2/features/dashboard/presentation/net_worth_visibility.dart';
import 'package:finanzapp_v2/features/splash/domain/splash_state.dart';
import 'package:finanzapp_v2/features/splash/presentation/splash_bootstrap_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _InstantVisibility extends NetWorthHiddenNotifier {
  @override
  bool build() => false;

  @override
  Future<void> get ready => Future<void>.value();
}

DashboardData _data() => DashboardData(
  totalBalance: 0,
  yearlyIncome: 0,
  yearlyExpense: 0,
  accounts: const [],
  pocketsTotals: const {},
  pocketsCounts: const {},
);

ProviderContainer _container({
  required bool hasSession,
  required Future<DashboardData> Function() dashboard,
  List<int>? dashboardCalls,
}) {
  final container = ProviderContainer(
    overrides: [
      splashHasSessionProvider.overrideWithValue(hasSession),
      netWorthHiddenProvider.overrideWith(_InstantVisibility.new),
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
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));

      expect(container.read(splashBootstrapProvider), SplashState.ready);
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
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.flushMicrotasks();
      expect(container.read(splashBootstrapProvider), SplashState.connecting);
      expect(calls, hasLength(1));

      completer.complete(_data());
      async.flushMicrotasks();
      expect(container.read(splashBootstrapProvider), SplashState.ready);
    });
  });

  test('a failing dashboard preload still lets the app in', () {
    fakeAsync((async) {
      final container = _container(
        hasSession: true,
        dashboard: () async => throw Exception('network down'),
      );
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.flushMicrotasks();

      expect(container.read(splashBootstrapProvider), SplashState.ready);
    });
  });

  test('a hanging dashboard preload gives up after the cap', () {
    fakeAsync((async) {
      final container = _container(
        hasSession: true,
        dashboard: () => Completer<DashboardData>().future,
      );
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.elapse(kPreloadTimeout - const Duration(seconds: 1));
      expect(container.read(splashBootstrapProvider), SplashState.connecting);

      async.elapse(const Duration(seconds: 2));
      expect(container.read(splashBootstrapProvider), SplashState.ready);
    });
  });

  test('a successful preload stays cached for the home, then is released', () {
    fakeAsync((async) {
      var builds = 0;
      final container = ProviderContainer(
        overrides: [
          splashHasSessionProvider.overrideWithValue(true),
          netWorthHiddenProvider.overrideWith(_InstantVisibility.new),
          dashboardProvider.overrideWith((ref) async {
            builds++;
            return _data();
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.flushMicrotasks();
      expect(container.read(splashBootstrapProvider), SplashState.ready);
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
          splashHasSessionProvider.overrideWithValue(true),
          netWorthHiddenProvider.overrideWith(_InstantVisibility.new),
          dashboardProvider.overrideWith((ref) async {
            builds++;
            throw Exception('network down');
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(splashBootstrapProvider, (_, _) {});

      container.read(splashBootstrapProvider.notifier).start();
      async.flushMicrotasks();
      expect(container.read(splashBootstrapProvider), SplashState.ready);

      // The home screen mounts after the splash exit animation.
      async.elapse(const Duration(milliseconds: 500));
      container.read(dashboardProvider.future).ignore();
      async.flushMicrotasks();
      expect(builds, 2);
    });
  });

  test(
    'offline start (socket error) still reaches ready and lets the app in',
    () {
      fakeAsync((async) {
        final container = _container(
          hasSession: true,
          dashboard: () async => throw const SocketException('offline'),
        );
        container.listen(splashBootstrapProvider, (_, _) {});

        container.read(splashBootstrapProvider.notifier).start();
        async.flushMicrotasks();

        expect(container.read(splashBootstrapProvider), SplashState.ready);
      });
    },
  );

  test(
    'a hanging offline preload is ready exactly at the cap, never later',
    () {
      fakeAsync((async) {
        final container = _container(
          hasSession: true,
          dashboard: () => Completer<DashboardData>().future,
        );
        container.listen(splashBootstrapProvider, (_, _) {});

        container.read(splashBootstrapProvider.notifier).start();
        async.elapse(kPreloadTimeout + const Duration(milliseconds: 1));
        async.flushMicrotasks();

        expect(container.read(splashBootstrapProvider), SplashState.ready);
      });
    },
  );

  test('the splash is a pure bootstrap: only connecting and ready exist', () {
    expect(SplashState.values, [SplashState.connecting, SplashState.ready]);
  });
}
