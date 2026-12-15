import 'dart:async';

import 'package:finanzapp_v2/core/navigation/app_sections.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:finanzapp_v2/features/dashboard/data/quick_access_local_store.dart';
import 'package:finanzapp_v2/features/dashboard/data/supabase_quick_access_repository.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_repository.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_selection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final quickAccessRepositoryProvider = Provider<QuickAccessRepository>((ref) {
  return SupabaseQuickAccessRepository(ref.watch(supabaseClientProvider));
});

final quickAccessLocalStoreProvider = Provider<QuickAccessLocalStore>(
  (ref) => const QuickAccessLocalStore(),
);

/// Usuario dueño de la selección. Al cambiar de usuario se recarga.
final quickAccessUserIdProvider = Provider<String?>((ref) {
  return ref.watch(userProvider)?.id ??
      ref.watch(supabaseClientProvider).auth.currentUser?.id;
});

/// Catálogo de secciones (inyectable en tests).
final appSectionsProvider = Provider<List<AppSection>>((ref) => appSections);

/// Accesos rápidos del resumen.
///
/// Carga primero la caché local (rápido, sin red) y luego, con sesión,
/// Supabase manda: si hay copia remota reemplaza la local; si no la hay se
/// sube la local. Si hay cambios locales sin subir (`dirty`), se suben en vez
/// de bajar la remota, para no perder lo que se cambió sin conexión.
class QuickAccessController extends AsyncNotifier<QuickAccessSelection> {
  int _generation = 0;
  int _edits = 0;
  QuickAccessSelection? _latest;
  Future<void> _remoteQueue = Future<void>.value();

  String? get _userId => ref.read(quickAccessUserIdProvider);
  List<AppSection> get _catalog => ref.read(appSectionsProvider);
  QuickAccessLocalStore get _store => ref.read(quickAccessLocalStoreProvider);

  @override
  Future<QuickAccessSelection> build() async {
    final userId = ref.watch(quickAccessUserIdProvider);
    final catalog = ref.watch(appSectionsProvider);
    final generation = ++_generation;
    _edits = 0;

    final local = await _store.read(userId);
    final merged = mergeQuickAccess(local.selection, catalog);
    _latest = merged;
    if (local.selection != null &&
        (local.fromLegacy || merged != local.selection)) {
      // Migra la clave antigua o agrega secciones nuevas a la caché.
      await _store.write(userId, merged, dirty: local.dirty);
    }
    if (userId != null) {
      unawaited(_syncFromRemote(generation, userId, merged, local));
    }
    return merged;
  }

  Future<void> _syncFromRemote(
    int generation,
    String userId,
    QuickAccessSelection merged,
    LocalQuickAccess local,
  ) async {
    try {
      if (local.dirty) {
        await _push(userId, merged);
        return;
      }
      final editsAtStart = _edits;
      final remote = await ref.read(quickAccessRepositoryProvider).fetch();
      if (generation != _generation) return;
      if (_edits != editsAtStart) {
        // Cambió algo mientras llegaba la respuesta: gana lo local.
        final current = state.valueOrNull;
        if (current != null) await _push(userId, current);
        return;
      }
      if (remote == null) {
        if (local.selection != null) await _push(userId, merged);
        return;
      }
      final fromRemote = mergeQuickAccess(remote, _catalog);
      _latest = fromRemote;
      state = AsyncData(fromRemote);
      await _store.write(userId, fromRemote, dirty: false);
    } catch (e) {
      // Sin red o sin la migración 060: se sigue con la copia local, que
      // queda marcada para subirse en el próximo arranque.
      debugPrint('Quick access sync failed: $e');
    }
  }

  /// Sube [selection] a Supabase. Las subidas van en fila para que una vieja
  /// no pise a una más nueva.
  Future<void> _push(String userId, QuickAccessSelection selection) {
    final next = _remoteQueue.then((_) async {
      await ref.read(quickAccessRepositoryProvider).save(selection);
      if (_userId == userId && _latest == selection) {
        await _store.markClean(userId);
      }
    });
    _remoteQueue = next.catchError((Object e) {
      debugPrint('Quick access save failed: $e');
    });
    return next;
  }

  /// Activa o desactiva una sección. Se guarda en el teléfono al instante.
  Future<void> setEnabled(String sectionId, {required bool value}) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final next = current.toggle(sectionId, value: value);
    _edits++;
    _latest = next;
    state = AsyncData(next);
    await _store.write(_userId, next, dirty: true);
  }

  /// Sube la selección actual a Supabase (al cerrar el diálogo con "Listo").
  Future<void> syncNow() async {
    final current = state.valueOrNull;
    final userId = _userId;
    if (current == null || userId == null) return;
    try {
      await _push(userId, current);
    } catch (_) {
      // Ya se registró en _push; queda pendiente (dirty) para el próximo arranque.
    }
  }
}

final quickAccessProvider =
    AsyncNotifierProvider<QuickAccessController, QuickAccessSelection>(
      QuickAccessController.new,
    );
