import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../../dashboard/data/dashboard_provider.dart';
import '../../dashboard/presentation/net_worth_visibility.dart';
import '../domain/splash_state.dart';

/// Longest the splash waits for the dashboard preload before letting the app in.
/// The preload is only a head start: the home screen loads its own data.
const Duration kPreloadTimeout = Duration(seconds: 8);

/// How long a successful preload stays cached after the splash so the home
/// screen reuses it instead of loading everything a second time.
const Duration kPreloadKeepAlive = Duration(seconds: 10);

/// Whether there is a signed-in Supabase session (overridable in tests).
final splashHasSessionProvider = Provider<bool>(
  (ref) => ref.read(supabaseClientProvider).auth.currentSession != null,
);

/// Notifier that drives the splash screen: with a session it preloads the
/// dashboard (bounded by [kPreloadTimeout], failures ignored) and then reports
/// `ready`. Offline or failing preloads still end in `ready`: the app never
/// blocks on the network.
class SplashBootstrapNotifier extends Notifier<SplashState> {
  @override
  SplashState build() => SplashState.connecting;

  /// Start the splash bootstrap.
  void start() {
    state = SplashState.connecting;
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await ref.read(netWorthHiddenProvider.notifier).ready;
    if (ref.read(splashHasSessionProvider)) {
      // The dashboard provider is auto-dispose: hold a listener so the preload
      // survives until the home screen subscribes to it.
      final hold = ref.listen(dashboardProvider, (_, _) {});
      try {
        await ref.read(dashboardProvider.future).timeout(kPreloadTimeout);
        Timer(kPreloadKeepAlive, hold.close);
      } catch (e) {
        debugPrint('[Splash] Dashboard preload skipped: $e');
        hold.close();
      }
    }
    state = SplashState.ready;
  }
}

/// Provider for the splash bootstrap notifier.
final splashBootstrapProvider =
    NotifierProvider<SplashBootstrapNotifier, SplashState>(
      SplashBootstrapNotifier.new,
    );
