import 'package:finanzapp_v2/core/branding/bank_brand.dart';
import 'package:finanzapp_v2/core/branding/bank_brands.dart';
import 'package:finanzapp_v2/core/branding/brand_fallback.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:flutter/material.dart';
import 'package:finanzapp_v2/shared/ui/widgets/brand_symbol.dart';

/// Avatar de identidad de marca para la lista de cuentas (SDD #8, Fase 2).
///
/// - Marca conocida CON asset -> chip con el LOGO oficial (SvgPicture para .svg,
///   Image para .png) en `BoxFit.contain` con padding interno. El COLOR del chip
///   es ADAPTATIVO a la luminancia del logo (identificado con un contact-sheet
///   de los 13 logos sobre chip claro):
///     - logos OSCUROS ([_darkLogos]: bancolombia, nequi, pibank, paypal) ->
///       chip CLARO garantizado (casi blanco) en ambos temas, para no perderse
///       sobre un chip oscuro;
///     - logos CLAROS ([_lightLogos]: trii, payu, dolarapp, arq) -> chip OSCURO
///       garantizado (casi negro) en ambos temas, porque sobre un chip
///       claro/blanco DESAPARECÍAN (ej. el verde brillante de Trii);
///     - el resto (contraste medio) -> chip neutro dark-safe (`subtleFill`).
/// - Logo monocromo (`tintLogo`, Simple Icons) -> chip del color de marca con el
///   logo TEÑIDO: blanco sobre marcas oscuras, casi negro sobre claras
///   (luminancia de `BankBrand.glyphColor`).
/// - Marca conocida SIN asset -> gradiente de marca con su icono o monograma
///   (blanco u oscuro según luminancia). Cuentas `cash` sin marca -> efectivo.
/// - Marca desconocida -> contenedor con el color estable por hash a baja
///   opacidad y el monograma en ese mismo color (legible en ambos brillos).
/// - Nombre vacío -> icono por `type` (preserva el comportamiento previo del
///   leading como fallback final).
class BankAvatar extends StatelessWidget {
  final String name;
  final String type;
  final double size;

  const BankAvatar({
    super.key,
    required this.name,
    required this.type,
    this.size = 44,
  });

  /// Ids cuyo logo es OSCURO sobre transparente: sobre un chip oscuro se
  /// perderían. Se les fuerza un chip claro en ambos temas. (Decisión del
  /// GAP `logoIsDark`: lista const aquí, sin tocar el value object BankBrand.)
  static const Set<String> _darkLogos = {
    'bancolombia',
    'nequi',
    'pibank',
    'paypal',
  };

  /// Ids cuyo logo es CLARO (verde brillante / lima / crema): sobre un chip
  /// claro/blanco DESAPARECEN. Se les fuerza un chip OSCURO en ambos temas.
  /// Identificados con un contact-sheet de los 13 logos sobre chip blanco:
  ///   - trii      (#02FB7E verde brillante — casi invisible sobre blanco),
  ///   - payu      (#A6C307 lima — muy pálido sobre blanco),
  ///   - dolarapp  (verde brillante — el billete pierde contraste),
  ///   - arq       (crema/beige — invisible sobre casi-blanco).
  static const Set<String> _lightLogos = {
    'trii',
    'payu',
    'dolarapp',
    'arq',
    'lulobank', // wordmark lima (#E6FF00): desaparece sobre chip claro
  };

  /// Fondo del chip para logos OSCUROS: casi blanco, garantizado en ambos temas.
  static const Color darkLogoChipColor = Color(0xFFF5F5F7);

  /// Fondo del chip para logos CLAROS: casi negro, garantizado en ambos temas.
  static const Color lightLogoChipColor = Color(0xFF1E1E1E);

  /// Resuelve el color de fondo del chip para una marca (por `id`):
  ///   - logo OSCURO  -> [darkLogoChipColor] (chip claro garantizado),
  ///   - logo CLARO   -> [lightLogoChipColor] (chip oscuro garantizado),
  ///   - resto        -> null (el caller usa su chip neutro dark-safe).
  /// `isDark` se acepta para futuras variaciones por tema, pero hoy el chip de
  /// contraste es el mismo en ambos brillos (forzado a propósito).
  static Color? chipBackgroundColorFor(String? id, {required bool isDark}) {
    if (id == null) return null;
    if (_lightLogos.contains(id)) return lightLogoChipColor;
    if (_darkLogos.contains(id)) return darkLogoChipColor;
    return null;
  }

  IconData _typeIcon() {
    switch (type.toLowerCase()) {
      case 'cash':
        return Icons.account_balance_wallet;
      case 'savings':
        return Icons.savings;
      case 'checking':
        return Icons.account_balance;
      case 'credit':
        return Icons.credit_card;
      case 'investment':
        return Icons.trending_up;
      default:
        return Icons.account_balance_wallet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final brand = resolveBrand(name, type: type);
    final radius = BorderRadius.circular(AppSpacing.buttonRadius);

    if (brand != null && brand.asset != null) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      if (brand.tintLogo) {
        // Logo monocromo: chip del color de marca + glifo con contraste
        // (blanco sobre marcas oscuras, casi negro sobre amarillo/lima).
        return _LogoChip(
          brand: brand,
          forcedChipColor: brand.primary,
          tint: brand.glyphColor,
          size: size,
          radius: radius,
        );
      }
      return _LogoChip(
        brand: brand,
        forcedChipColor: chipBackgroundColorFor(brand.id, isDark: isDark),
        size: size,
        radius: radius,
      );
    }

    if (brand != null) {
      // Marca conocida sin asset: icono o monograma con contraste sobre el
      // gradiente de marca.
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: brand.gradient,
          borderRadius: radius,
        ),
        alignment: Alignment.center,
        child: brand.icon != null
            ? Icon(
                brand.icon,
                color: brand.glyphColor,
                size: AppSpacing.iconSizeMedium,
              )
            : Text(
                brand.monogramText,
                style: TextStyle(
                  color: brand.glyphColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
      );
    }

    // Desconocida: color estable por hash. La baja opacidad del fondo funciona
    // sobre superficies claras y oscuras; el monograma usa el color pleno.
    final c = fallbackColorFor(name);
    final isEmpty = name.trim().isEmpty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: radius,
      ),
      alignment: Alignment.center,
      child: isEmpty
          ? Icon(_typeIcon(), color: c, size: AppSpacing.iconSizeMedium)
          : Text(
              monogramFor(name),
              style: TextStyle(
                color: c,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
    );
  }

  /// Acento de marca para detalles sutiles del tile (barra/borde). Devuelve el
  /// `primary` de la marca detectada, o null si es desconocida.
  static Color? accentFor(String name, {String? type}) =>
      resolveBrand(name, type: type)?.primary;
}

/// Chip que pinta el logo oficial de una marca con padding interno. El color de
/// fondo es ADAPTATIVO: si [forcedChipColor] viene dado (logo oscuro -> chip
/// claro; logo claro -> chip oscuro) se usa; si es null, cae al chip neutro
/// dark-safe (`subtleFill`).
class _LogoChip extends StatelessWidget {
  final BankBrand brand;
  final Color? forcedChipColor;

  /// Color de teñido para logos monocromos; null en logos a color.
  final Color? tint;
  final double size;
  final BorderRadius radius;

  const _LogoChip({
    required this.brand,
    required this.forcedChipColor,
    this.tint,
    required this.size,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    // Logo oscuro/claro -> chip forzado (claro/oscuro) en ambos temas para que
    // el logo nunca se pierda. Resto -> chip neutro dark-safe.
    final chipColor = forcedChipColor ?? context.subtleFill();

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(color: chipColor, borderRadius: radius),
      alignment: Alignment.center,
      child: BrandSymbol(
        brand: brand,
        height: size - 2 * AppSpacing.sm,
        color: tint ?? brand.primary,
      ),
    );
  }
}
