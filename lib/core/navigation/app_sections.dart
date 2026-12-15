import 'package:flutter/material.dart';

/// Grupo visual del menú lateral. Entre grupos el drawer pone un divisor.
enum AppSectionGroup { main, tools, other }

/// Una sección navegable de la app.
///
/// [appSections] es la única fuente de verdad: el menú lateral, los accesos
/// rápidos del resumen y el diálogo "Personalizar Accesos" se construyen a
/// partir de esta lista. Una sección nueva se agrega aquí (y su pantalla en
/// `router.dart`, usando [path]) y aparece sola en todos esos lugares.
class AppSection {
  const AppSection({
    required this.id,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.path,
    required this.group,
    String? shortLabel,
    this.quickAccess = true,
    this.defaultQuickAccess = true,
  }) : shortLabel = shortLabel ?? label;

  /// Identificador estable. Es lo que se guarda en las preferencias: nunca
  /// cambiarlo (la etiqueta sí se puede cambiar sin perder la selección).
  final String id;

  /// Texto del menú lateral.
  final String label;

  /// Texto corto del chip de acceso rápido y del diálogo de personalización.
  final String shortLabel;

  final IconData icon;
  final IconData selectedIcon;

  /// Ruta de go_router.
  final String path;

  final AppSectionGroup group;

  /// Si se puede elegir como acceso rápido en el resumen.
  final bool quickAccess;

  /// Si arranca marcado como acceso rápido (instalación nueva, o cuando la
  /// sección es nueva para alguien que ya tenía su selección guardada).
  final bool defaultQuickAccess;
}

/// Constantes de las secciones, para referenciarlas por nombre (rutas, tests).
abstract final class AppSections {
  static const resumen = AppSection(
    id: 'resumen',
    label: 'Resumen',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard,
    path: '/',
    group: AppSectionGroup.main,
    quickAccess: false,
    defaultQuickAccess: false,
  );

  static const hogar = AppSection(
    id: 'hogar',
    label: 'Hogar',
    icon: Icons.people_outlined,
    selectedIcon: Icons.people,
    path: '/household',
    group: AppSectionGroup.main,
  );

  static const metas = AppSection(
    id: 'metas',
    label: 'Metas y Presupuestos',
    shortLabel: 'Metas',
    icon: Icons.savings_outlined,
    selectedIcon: Icons.savings,
    path: '/budgets',
    group: AppSectionGroup.main,
  );

  static const historial = AppSection(
    id: 'historial',
    label: 'Historial de Transacciones',
    shortLabel: 'Historial',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
    path: '/transactions',
    group: AppSectionGroup.main,
  );

  static const cuentas = AppSection(
    id: 'cuentas',
    label: 'Mis Cuentas',
    shortLabel: 'Cuentas',
    icon: Icons.account_balance_outlined,
    selectedIcon: Icons.account_balance,
    path: '/accounts',
    group: AppSectionGroup.main,
    // El resumen ya muestra "Mis Cuentas"; se puede activar, no viene marcado.
    defaultQuickAccess: false,
  );

  static const inversion = AppSection(
    id: 'inversion',
    label: 'Herramientas de inversión',
    shortLabel: 'Inversión',
    icon: Icons.insights_outlined,
    selectedIcon: Icons.insights,
    path: '/investment-tools',
    group: AppSectionGroup.main,
  );

  static const automatico = AppSection(
    id: 'automatico',
    label: 'Pagos Automáticos',
    shortLabel: 'Automático',
    icon: Icons.autorenew,
    selectedIcon: Icons.autorenew,
    path: '/automation',
    group: AppSectionGroup.tools,
  );

  static const activos = AppSection(
    id: 'activos',
    label: 'Activos y Patrimonio',
    shortLabel: 'Activos',
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
    path: '/assets',
    group: AppSectionGroup.tools,
  );

  static const compraVenta = AppSection(
    id: 'compra_venta',
    label: 'Compra y venta',
    icon: Icons.storefront_outlined,
    selectedIcon: Icons.storefront,
    path: '/trades',
    group: AppSectionGroup.tools,
  );

  static const configuracion = AppSection(
    id: 'configuracion',
    label: 'Configuración',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    path: '/settings',
    group: AppSectionGroup.other,
    quickAccess: false,
    defaultQuickAccess: false,
  );

  static const declaracion = AppSection(
    id: 'declaracion',
    label: 'Declaración de Renta',
    shortLabel: 'Declaración',
    icon: Icons.assignment_outlined,
    selectedIcon: Icons.assignment,
    path: '/tax',
    group: AppSectionGroup.other,
  );
}

/// Todas las secciones, en el orden del menú lateral.
const List<AppSection> appSections = [
  AppSections.resumen,
  AppSections.hogar,
  AppSections.metas,
  AppSections.historial,
  AppSections.cuentas,
  AppSections.inversion,
  AppSections.automatico,
  AppSections.activos,
  AppSections.compraVenta,
  AppSections.configuracion,
  AppSections.declaracion,
];

/// Las secciones que se pueden elegir como acceso rápido, en orden.
List<AppSection> get quickAccessSections =>
    [for (final s in appSections) if (s.quickAccess) s];
