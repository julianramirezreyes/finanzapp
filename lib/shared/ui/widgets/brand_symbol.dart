import 'package:finanzapp_v2/core/branding/bank_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Símbolo de una marca de altura fija: su logo (SVG/PNG; los monocromos se
/// tiñen con [color]), o su icono, o su monograma. Compartido por avatar,
/// watermarks y encabezados para que toda marca mapeada se vea consistente.
class BrandSymbol extends StatelessWidget {
  final BankBrand brand;
  final double height;

  /// Color de teñido (logos `tintLogo`), del icono y del monograma.
  final Color color;

  const BrandSymbol({
    super.key,
    required this.brand,
    required this.height,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final asset = brand.asset;
    if (asset != null) {
      final isSvg = asset.toLowerCase().endsWith('.svg');
      return SizedBox(
        height: height,
        child: isSvg
            ? SvgPicture.asset(
                asset,
                fit: BoxFit.contain,
                colorFilter: brand.tintLogo
                    ? ColorFilter.mode(color, BlendMode.srcIn)
                    : null,
              )
            : Image.asset(asset, fit: BoxFit.contain),
      );
    }
    final icon = brand.icon;
    if (icon != null) {
      return SizedBox(
        height: height,
        child: Icon(icon, color: color, size: height),
      );
    }
    return SizedBox(
      height: height,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Text(
          brand.monogramText,
          style: TextStyle(color: color, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}
