import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the green home card hides patrimonio and cash.
///
/// The choice is stored on the phone. The splash waits for [ready] before
/// opening the home screen, so a hidden card does not flash the numbers.
class NetWorthHiddenNotifier extends Notifier<bool> {
  static const storageKey = 'net_worth_hidden';

  Future<void>? _ready;

  @override
  bool build() {
    final pending = _load();
    _ready = pending;
    return false;
  }

  Future<void> get ready => _ready ?? Future<void>.value();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(storageKey);
      if (saved != null) state = saved;
    } catch (_) {
      // Keep the numbers visible if the phone cannot read preferences.
    }
  }

  Future<void> toggle() async {
    final next = !state;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(storageKey, next);
    } catch (_) {
      // The eye still toggles for this session.
    }
  }
}

final netWorthHiddenProvider =
    NotifierProvider<NetWorthHiddenNotifier, bool>(NetWorthHiddenNotifier.new);
