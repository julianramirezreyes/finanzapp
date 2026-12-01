import 'package:flutter/material.dart';

import 'brand_fallback.dart';

/// Cómo se compara un alias de marca contra el nombre normalizado de la cuenta.
///
/// - [exact]: el nombre normalizado es idéntico al alias (ej. 'nu' SOLO si la
///   cuenta se llama exactamente "nu", nunca dentro de "menu").
/// - [word]: el alias aparece como palabra completa `(^|\s)alias(\s|$)`
///   (ej. 'paypal' matchea "paypal personal" pero NO "mipaypalito"). Default.
/// - [contains]: substring libre. Solo para marcas largas e inequívocas
///   (ej. 'mercadopago', 'davivienda').
enum MatchKind { exact, word, contains }

/// Una regla de detección para una marca. El [alias] ya viene normalizado
/// (minúsculas, sin acentos, separadores colapsados a un espacio).
class BrandMatcher {
  final String alias;
  final MatchKind kind;

  const BrandMatcher(this.alias, [this.kind = MatchKind.word]);
}

/// Value object inmutable que describe la identidad visual de una entidad
/// financiera. Agregar un banco = una línea de datos en `kBankBrands`, sin
/// tocar lógica.
class BankBrand {
  /// Identificador estable y único (ej. 'nequi'). NO es el displayName.
  final String id;

  /// Nombre presentable de la marca (ej. 'Nequi', 'DaviPlata').
  final String displayName;

  /// Color principal de la marca.
  final Color primary;

  /// Segundo stop del gradiente. Si es null se deriva oscureciendo [primary].
  final Color? secondary;

  /// Color seguro para texto/icono sobre una superficie clara (separado de
  /// [primary] para marcas cuyo color principal no contrasta, ej. amarillo
  /// Bancolombia).
  final Color accent;

  /// Path a un asset (SVG/PNG) de logo oficial. Fase 1 = null (monograma-first,
  /// cero assets binarios, cero riesgo de trademark).
  final String? asset;

  /// Reglas de detección, evaluadas en orden.
  final List<BrandMatcher> matchers;

  /// Icono opcional para marcas SIN archivo (ej. efectivo). Se usa en el avatar
  /// y como watermark cuando [asset] es null.
  final IconData? icon;

  /// Monograma explícito (1-2 letras). Si es null se deriva de [displayName].
  final String? monogram;

  /// true cuando [asset] es un SVG monocromo (Simple Icons) que debe TINTARSE
  /// en render (ColorFilter srcIn). Los logos originales a color van en false.
  final bool tintLogo;

  const BankBrand({
    required this.id,
    required this.displayName,
    required this.primary,
    this.secondary,
    required this.accent,
    this.asset,
    required this.matchers,
    this.icon,
    this.monogram,
    this.tintLogo = false,
  });

  /// Umbral de luminancia sobre el que el color principal se considera CLARO.
  static const double lightLuminance = 0.45;

  /// Glifo casi negro usado sobre marcas claras.
  static const Color darkGlyph = Color(0xFF1E1E1E);

  /// true si [primary] es claro (amarillo, lima...).
  bool get isLight => primary.computeLuminance() > lightLuminance;

  /// Color de glifo (logo/icono/monograma) con contraste sobre [primary]:
  /// blanco sobre marcas oscuras, casi negro sobre marcas claras.
  Color get glyphColor => isLight ? darkGlyph : Colors.white;

  /// Monograma a mostrar (explícito o derivado del nombre).
  String get monogramText => monogram ?? monogramFor(displayName);

  /// Color para marca de agua / glifos sobre la superficie de la app (claro u
  /// oscuro): marcas claras usan [accent] en tema claro; negros se invierten
  /// a blanco en tema oscuro.
  Color watermarkColor({required bool isDark}) {
    if (isDark && primary.computeLuminance() < 0.05) return Colors.white;
    if (!isDark && isLight) return accent;
    return primary;
  }

  /// Gradiente de marca para el avatar (topLeft -> bottomRight). Si no hay
  /// [secondary], oscurece [primary] para mantener un degradado legible.
  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [primary, secondary ?? _darken(primary, 0.14)],
      );

  static Color _darken(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withLightness((hsl.lightness - amount).clamp(0.0, 1.0))
        .toColor();
  }
}
