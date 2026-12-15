import 'dart:convert';

import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Guarda el comparador de dividendos solo en el dispositivo
/// (SharedPreferences). No toca Supabase ni el backend.
class DividendComparatorStorage {
  const DividendComparatorStorage();

  static const String storageKey = 'investment_tools.dividend_comparator.v1';

  Future<DividendComparatorState> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return const DividendComparatorState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return DividendComparatorState.fromJson(decoded);
      }
    } catch (_) {
      // Datos corruptos: se arranca vacío en lugar de romper la pantalla.
    }
    return const DividendComparatorState();
  }

  Future<void> save(DividendComparatorState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(state.toJson()));
  }
}

final dividendComparatorStorageProvider = Provider<DividendComparatorStorage>(
  (ref) => const DividendComparatorStorage(),
);
