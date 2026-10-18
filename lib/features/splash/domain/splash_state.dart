/// States of the splash bootstrap. The splash only waits for a bounded
/// dashboard preload and then lets the app in: there is no failure state
/// because a failed or offline preload is never a reason to block the user.
enum SplashState {
  /// Bootstrap running (session check and bounded dashboard preload).
  connecting,

  /// Bootstrap finished, ready to navigate.
  ready,
}
