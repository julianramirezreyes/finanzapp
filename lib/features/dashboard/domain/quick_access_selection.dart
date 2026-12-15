import 'package:finanzapp_v2/core/navigation/app_sections.dart';

/// Lo que el usuario eligió en "Personalizar Accesos".
///
/// Se guarda por id de sección ([AppSection.id]), nunca por etiqueta.
/// [known] son las secciones que el usuario ya vio en el diálogo: si una
/// sección del catálogo no está en [known] es nueva para él y toma su valor
/// por defecto, sin tocar lo que ya había elegido. Un [enabled] vacío es una
/// elección válida (no quiere accesos), no "sin datos".
///
/// Los ids que el catálogo no conoce (por ejemplo, guardados por una versión
/// más nueva de la app en otro teléfono) se ignoran al mostrar, pero se
/// conservan al guardar para no borrarle esa elección a la otra versión.
class QuickAccessSelection {
  const QuickAccessSelection({required this.enabled, required this.known});

  final List<String> enabled;
  final List<String> known;

  static const int schemaVersion = 1;

  /// Selección de una instalación nueva: los valores por defecto del catálogo.
  factory QuickAccessSelection.defaults(List<AppSection> catalog) {
    final sections = [
      for (final s in catalog)
        if (s.quickAccess) s,
    ];
    return QuickAccessSelection(
      enabled: [
        for (final s in sections)
          if (s.defaultQuickAccess) s.id,
      ],
      known: [for (final s in sections) s.id],
    );
  }

  /// Lee el JSON guardado. Devuelve null si no tiene la forma esperada.
  static QuickAccessSelection? fromJson(Object? json) {
    if (json is! Map) return null;
    final enabled = _stringList(json['enabled']);
    final known = _stringList(json['known']);
    if (enabled == null || known == null) return null;
    return QuickAccessSelection(enabled: enabled, known: known);
  }

  Map<String, Object> toJson() => {
    'v': schemaVersion,
    'enabled': enabled,
    'known': known,
  };

  /// ¿Está activa la sección [id]?
  bool isEnabled(String id) => enabled.contains(id);

  /// Ids activos que el catálogo conoce, en el orden del catálogo.
  List<AppSection> visibleSections(List<AppSection> catalog) => [
    for (final s in catalog)
      if (s.quickAccess && enabled.contains(s.id)) s,
  ];

  /// Devuelve una copia con [id] activado o desactivado.
  QuickAccessSelection toggle(String id, {required bool value}) {
    final next = [...enabled.where((e) => e != id)];
    if (value) next.add(id);
    return QuickAccessSelection(
      enabled: next,
      known: known.contains(id) ? known : [...known, id],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is QuickAccessSelection &&
      _sameList(other.enabled, enabled) &&
      _sameList(other.known, known);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(enabled), Object.hashAll(known));

  @override
  String toString() => 'QuickAccessSelection(enabled: $enabled, known: $known)';
}

/// Une lo guardado con el catálogo actual.
///
/// - Sin nada guardado: valores por defecto.
/// - Secciones nuevas (no están en [QuickAccessSelection.known]): se activan
///   solo si su [AppSection.defaultQuickAccess] es true.
/// - Secciones conocidas: se respeta la elección guardada, aunque sea "ninguna".
/// - Ids desconocidos: se conservan tal cual (ver [QuickAccessSelection]).
QuickAccessSelection mergeQuickAccess(
  QuickAccessSelection? saved,
  List<AppSection> catalog,
) {
  if (saved == null) return QuickAccessSelection.defaults(catalog);

  final enabled = <String>[];
  final known = <String>[];
  for (final s in catalog) {
    if (!s.quickAccess) continue;
    known.add(s.id);
    final isNew = !saved.known.contains(s.id);
    if (isNew ? s.defaultQuickAccess : saved.enabled.contains(s.id)) {
      enabled.add(s.id);
    }
  }
  final catalogIds = {for (final s in catalog) s.id};
  for (final id in saved.known) {
    if (!catalogIds.contains(id) && !known.contains(id)) known.add(id);
  }
  for (final id in saved.enabled) {
    if (!catalogIds.contains(id) && !enabled.contains(id)) enabled.add(id);
  }
  return QuickAccessSelection(enabled: enabled, known: known);
}

/// Etiquetas que guardaba la versión anterior (clave `quick_actions_enabled`)
/// y el id de sección que les corresponde.
const Map<String, String> legacyQuickAccessLabels = {
  'Historial': 'historial',
  'Metas': 'metas',
  'Hogar': 'hogar',
  'Automático': 'automatico',
  'Activos': 'activos',
  'Compra y venta': 'compra_venta',
  'Declaración': 'declaracion',
};

/// Convierte la selección por etiquetas de la versión anterior.
///
/// La versión anterior trataba una lista vacía como "sin datos" y mostraba
/// todo, así que una lista vacía o nula se trata como no guardada. "Compra y
/// venta" solo cuenta como vista si ya se había marcado
/// `quick_actions_seen_trades`.
QuickAccessSelection? quickAccessFromLegacy(
  List<String>? labels, {
  required bool tradesSeen,
}) {
  if (labels == null || labels.isEmpty) return null;
  final enabled = <String>[
    for (final label in labels) ?legacyQuickAccessLabels[label],
  ];
  final known = <String>[
    for (final id in legacyQuickAccessLabels.values)
      if (id != 'compra_venta' || tradesSeen) id,
  ];
  return QuickAccessSelection(enabled: enabled, known: known);
}

List<String>? _stringList(Object? value) {
  if (value is! List) return null;
  return [
    for (final e in value)
      if (e is String) e,
  ];
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
