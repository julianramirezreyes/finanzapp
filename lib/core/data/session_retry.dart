import 'data_failure.dart';

/// Runs [action]; if it fails with [UnauthenticatedFailure], refreshes the
/// session once and retries once.
///
/// This preserves what the Dio interceptor does today for 401s. If [refresh]
/// throws the session is dead: [signOut] is called (the session invalidator
/// then clears user data) and the original failure is surfaced. A second
/// unauthenticated failure after a successful refresh is surfaced as-is, so
/// there is never more than one refresh or one retry.
Future<T> withSessionRetry<T>(
  Future<T> Function() action, {
  required Future<void> Function() refresh,
  required Future<void> Function() signOut,
}) async {
  try {
    return await action();
  } on UnauthenticatedFailure catch (failure) {
    try {
      await refresh();
    } catch (_) {
      try {
        await signOut();
      } catch (_) {
        // The original failure is what the caller needs to see.
      }
      throw failure;
    }
    return action();
  }
}
