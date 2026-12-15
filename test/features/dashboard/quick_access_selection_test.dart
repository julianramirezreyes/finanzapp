import 'package:finanzapp_v2/core/navigation/app_sections.dart';
import 'package:finanzapp_v2/features/dashboard/data/quick_access_local_store.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_repository.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_selection.dart';
import 'package:finanzapp_v2/features/dashboard/presentation/quick_access_controller.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/investment_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _a = AppSection(
  id: 'a',
  label: 'A',
  icon: Icons.abc,
  selectedIcon: Icons.abc,
  path: '/a',
  group: AppSectionGroup.main,
);
const _b = AppSection(
  id: 'b',
  label: 'B',
  icon: Icons.abc,
  selectedIcon: Icons.abc,
  path: '/b',
  group: AppSectionGroup.main,
);
const _offByDefault = AppSection(
  id: 'off',
  label: 'Off',
  icon: Icons.abc,
  selectedIcon: Icons.abc,
  path: '/off',
  group: AppSectionGroup.main,
  defaultQuickAccess: false,
);
const _notQuick = AppSection(
  id: 'menu',
  label: 'Solo menú',
  icon: Icons.abc,
  selectedIcon: Icons.abc,
  path: '/menu',
  group: AppSectionGroup.other,
  quickAccess: false,
);

class _FakeRepo implements QuickAccessRepository {
  _FakeRepo(this.remote);
  QuickAccessSelection? remote;
  final saved = <QuickAccessSelection>[];

  @override
  Future<QuickAccessSelection?> fetch() async => remote;

  @override
  Future<void> save(QuickAccessSelection selection) async {
    saved.add(selection);
    remote = selection;
  }
}

void main() {
  group('registro de secciones', () {
    test('ids únicos y rutas únicas', () {
      final ids = appSections.map((s) => s.id).toSet();
      final paths = appSections.map((s) => s.path).toSet();
      expect(ids.length, appSections.length);
      expect(paths.length, appSections.length);
    });

    test('Herramientas de inversión es un acceso rápido', () {
      expect(quickAccessSections, contains(AppSections.inversion));
      expect(AppSections.inversion.path, InvestmentToolsRoutes.hub);
    });

    test('las etiquetas antiguas apuntan a secciones existentes', () {
      final ids = appSections.map((s) => s.id).toSet();
      expect(ids.containsAll(legacyQuickAccessLabels.values), isTrue);
    });
  });

  group('mergeQuickAccess', () {
    const catalog = [_a, _b, _offByDefault, _notQuick];

    test('sin nada guardado usa los valores por defecto', () {
      final merged = mergeQuickAccess(null, catalog);
      expect(merged.enabled, ['a', 'b']);
      expect(merged.known, ['a', 'b', 'off']);
    });

    test('respeta la elección guardada, incluso vacía', () {
      const saved = QuickAccessSelection(enabled: [], known: ['a', 'b', 'off']);
      expect(mergeQuickAccess(saved, catalog).enabled, isEmpty);
    });

    test('una sección nueva toma su valor por defecto sin borrar lo demás', () {
      const saved = QuickAccessSelection(enabled: ['a'], known: ['a']);
      final merged = mergeQuickAccess(saved, catalog);
      expect(merged.enabled, ['a', 'b']);
      expect(merged.known, ['a', 'b', 'off']);
    });

    test('ignora ids desconocidos al mostrar pero los conserva', () {
      const saved = QuickAccessSelection(
        enabled: ['futura', 'b'],
        known: ['a', 'b', 'off', 'futura'],
      );
      final merged = mergeQuickAccess(saved, catalog);
      expect(merged.visibleSections(catalog).map((s) => s.id), ['b']);
      expect(merged.enabled, ['b', 'futura']);
      expect(merged.known, contains('futura'));
    });

    test('una sección que no es acceso rápido nunca se muestra', () {
      const saved = QuickAccessSelection(
        enabled: ['menu', 'a'],
        known: ['a', 'b', 'off'],
      );
      final merged = mergeQuickAccess(saved, catalog);
      expect(merged.visibleSections(catalog).map((s) => s.id), ['a']);
    });

    test('ida y vuelta por JSON', () {
      const sel = QuickAccessSelection(enabled: ['a'], known: ['a', 'b']);
      expect(QuickAccessSelection.fromJson(sel.toJson()), sel);
      expect(QuickAccessSelection.fromJson({'enabled': 'x'}), isNull);
    });
  });

  group('selección antigua por etiquetas', () {
    test('se convierte a ids y Herramientas de inversión entra marcada', () {
      final legacy = quickAccessFromLegacy([
        'Historial',
        'Hogar',
        'Compra y venta',
      ], tradesSeen: true);
      final merged = mergeQuickAccess(legacy, appSections);
      expect(merged.enabled, [
        'hogar',
        'historial',
        'inversion',
        'compra_venta',
      ]);
      expect(merged.isEnabled('declaracion'), isFalse);
      expect(merged.isEnabled('cuentas'), isFalse);
    });

    test('lista vacía o nula cuenta como no guardada', () {
      expect(quickAccessFromLegacy(null, tradesSeen: false), isNull);
      expect(quickAccessFromLegacy([], tradesSeen: true), isNull);
    });
  });

  group('QuickAccessController', () {
    ProviderContainer makeContainer(_FakeRepo repo, {String? userId = 'u1'}) {
      final container = ProviderContainer(
        overrides: [
          quickAccessRepositoryProvider.overrideWithValue(repo),
          quickAccessUserIdProvider.overrideWithValue(userId),
          appSectionsProvider.overrideWithValue(const [_a, _b, _offByDefault]),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test(
      'lo remoto manda al iniciar sesión y queda en la caché local',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repo = _FakeRepo(
          const QuickAccessSelection(enabled: ['b'], known: ['a', 'b', 'off']),
        );
        final container = makeContainer(repo);
        await container.read(quickAccessProvider.future);
        await settle();
        await settle();

        expect(container.read(quickAccessProvider).value!.enabled, ['b']);
        final local = await const QuickAccessLocalStore().read('u1');
        expect(local.selection!.enabled, ['b']);
        expect(local.dirty, isFalse);
      },
    );

    test(
      'desmarcar todo se conserva al reabrir (antes volvían todos)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repo = _FakeRepo(null);
        var container = makeContainer(repo);
        await container.read(quickAccessProvider.future);
        final notifier = container.read(quickAccessProvider.notifier);
        await notifier.setEnabled('a', value: false);
        await notifier.setEnabled('b', value: false);
        await notifier.syncNow();
        expect(repo.saved.last.enabled, isEmpty);

        container = makeContainer(_FakeRepo(null));
        final reloaded = await container.read(quickAccessProvider.future);
        expect(reloaded.enabled, isEmpty);
      },
    );

    test('tras reinstalar (sin caché local) recupera lo de Supabase', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = _FakeRepo(
        const QuickAccessSelection(enabled: ['a'], known: ['a', 'b', 'off']),
      );
      final container = makeContainer(repo);
      await container.read(quickAccessProvider.future);
      await settle();
      await settle();
      expect(container.read(quickAccessProvider).value!.enabled, ['a']);
    });

    test(
      'cambios locales sin subir se suben en vez de bajar lo remoto',
      () async {
        SharedPreferences.setMockInitialValues({
          QuickAccessLocalStore.legacyKey: ['Hogar'],
          QuickAccessLocalStore.legacyTradesSeenKey: true,
        });
        final repo = _FakeRepo(null);
        final container = makeContainer(repo);
        await container.read(quickAccessProvider.future);
        await settle();
        await settle();
        expect(repo.saved, isNotEmpty);
        final local = await const QuickAccessLocalStore().read('u1');
        expect(local.dirty, isFalse);
      },
    );
  });
}
