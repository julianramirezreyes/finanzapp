import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../../dashboard/data/dashboard_provider.dart';
import '../domain/splash_state.dart';

/// Longest the splash waits for the dashboard preload before letting the app in.
/// The preload is only a head start: the home screen loads its own data.
const Duration kPreloadTimeout = Duration(seconds: 8);

/// Whether there is a signed-in Supabase session (overridable in tests).
final splashHasSessionProvider = Provider<bool>(
  (ref) => ref.read(supabaseClientProvider).auth.currentSession != null,
);

/// Notifier that drives the splash screen: with a session it preloads the
/// dashboard (bounded by [kPreloadTimeout], failures ignored) and then reports
/// `ready`. It never contacts the Go backend.
class SplashHealthNotifier extends Notifier<SplashState> {
  @override
  SplashState build() => SplashState.connecting;

  /// Start the splash bootstrap.
  void startPolling() {
    state = SplashState.connecting;
    unawaited(_bootstrap());
  }

  /// Run the bootstrap again.
  void retry() => startPolling();

  Future<void> _bootstrap() async {
    if (ref.read(splashHasSessionProvider)) {
      try {
        await ref.read(dashboardProvider.future).timeout(kPreloadTimeout);
      } catch (e) {
        debugPrint('[Splash] Dashboard preload skipped: $e');
      }
    }
    state = SplashState.ready;
  }
}

/// Provider for splash health notifier.
final splashHealthProvider =
    NotifierProvider<SplashHealthNotifier, SplashState>(
      SplashHealthNotifier.new,
    );
