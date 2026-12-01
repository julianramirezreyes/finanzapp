import 'package:finanzapp_v2/core/branding/bank_brands.dart';
import 'package:finanzapp_v2/core/branding/brand_fallback.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:flutter/material.dart';
import 'package:finanzapp_v2/shared/ui/widgets/brand_symbol.dart';

/// Superficie de tarjeta de cuenta con identidad de marca (SDD #8, Fase 2 —
/// Diseño A). Envuelve el contenido del tile (el `Row`) con:
///
/// 1. Un WASH horizontal del color de la marca (`accentFor` o `fallbackColorFor`)
///    que se difumina desde la izquierda hacia transparente — sutil y
///    brightness-aware (`stateFill`).
/// 2. Una WATERMARK del logo del banco CENTRADA en el espacio vacío de la
///    tarjeta (no sobre el saldo de la derecha), tenue (opacidad ~0.08) y
///    recortada por las esquinas redondeadas.
/// 3. El `child` con padding (que MIGRA aquí desde el AppCard para que el wash y
///    la watermark lleguen al borde de la tarjeta).
///
/// El recorte lo aporta este widget (ClipRRect propio) para no tocar AppCard.
/// Toda marca mapeada dibuja watermark: logo, icono o monograma grande (marcas
/// sin archivo). Si la marca es desconocida degrada a solo wash + child.
class BrandedAccountSurface extends StatelessWidget {
  final String name;
  final Widget child;
  final EdgeInsets? padding;

  /// Tipo de cuenta ('cash', 'savings'...). Solo se usa como fallback: una
  /// cuenta 'cash' sin marca por nombre se pinta con la marca de efectivo.
  final String? type;

  const BrandedAccountSurface({
    super.key,
    required this.name,
    required this.child,
    this.padding,
    this.type,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppSpacing.cardRadius);
    final brand = resolveBrand(name, type: type);
    final washColor = context.stateFill(
      brand?.primary ?? fallbackColorFor(name),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          // Capa 0: wash difuminado desde la izquierda.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [washColor, Colors.transparent],
                ),
              ),
            ),
          ),
          // Capa 1: watermark del logo CENTRADA en el espacio vacío (no sobre
          // el saldo de la derecha). Tenue y recortada por el ClipRRect.
          if (brand != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Opacity(
                    key: const ValueKey('brand-watermark'),
                    opacity: 0.08,
                    child: BrandSymbol(
                      brand: brand,
                      height: 46,
                      color: brand.watermarkColor(isDark: isDark),
                    ),
                  ),
                ),
              ),
            ),
          // Capa 2: contenido con padding (migrado del AppCard).
          Padding(
            padding: padding ?? const EdgeInsets.all(AppSpacing.md),
            child: child,
          ),
        ],
      ),
    );
  }
}
