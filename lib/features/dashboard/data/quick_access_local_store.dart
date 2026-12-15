import 'dart:convert';

import 'package:finanzapp_v2/features/dashboard/domain/quick_access_selection.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lo que hay en el teléfono para un usuario.
class LocalQuickAccess {
  const LocalQuickAccess({
    required this.selection,
    required this.dirty,
    this.fromLegacy = false,
  });

  /// null: nunca se guardó nada en este teléfono.
  final QuickAccessSelection? selection;

  /// true: hay cambios locales que todavía no llegaron a Supabase.
  final bool dirty;

  /// true: viene de la clave de la versión anterior y aún no se migró.
  final bool fromLegacy;
}

/// Caché local de los accesos rápidos en SharedPreferences, por usuario.
class QuickAccessLocalStore {
  const QuickAccessLocalStore();

  /// Claves de la versión anterior (lista de etiquetas, sin usuario).
  static const legacyKey = 'quick_actions_enabled';
  static const legacyTradesSeenKey = 'quick_actions_seen_trades';

  static String selectionKey(String? userId) =>
      'quick_access_v1_${userId ?? 'anon'}';
  static String dirtyKey(String? userId) =>
      'quick_access_v1_dirty_${userId ?? 'anon'}';

  Future<LocalQuickAccess> read(String? userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(selectionKey(userId));
    if (raw != null) {
      QuickAccessSelection? selection;
      try {
        selection = QuickAccessSelection.fromJson(jsonDecode(raw));
      } on FormatException {
        selection = null;
      }
      if (selection != null) {
        return LocalQuickAccess(
          selection: selection,
          dirty: prefs.getBool(dirtyKey(userId)) ?? false,
        );
      }
    }
    // Primera vez con esta versión: se toma lo que guardó la anterior y se
    // marca para subirlo a Supabase.
    final legacy = quickAccessFromLegacy(
      prefs.getStringList(legacyKey),
      tradesSeen: prefs.getBool(legacyTradesSeenKey) == true,
    );
    return LocalQuickAccess(
      selection: legacy,
      dirty: legacy != null,
      fromLegacy: legacy != null,
    );
  }

  Future<void> write(
    String? userId,
    QuickAccessSelection selection, {
    required bool dirty,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(selectionKey(userId), jsonEncode(selection.toJson()));
    await prefs.setBool(dirtyKey(userId), dirty);
  }

  Future<void> markClean(String? userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(dirtyKey(userId), false);
  }
}
