/// The per-category UVT multipliers (and the default UVT) for a tax year.
class TaxThresholds {
  const TaxThresholds({
    required this.uvtValue,
    required this.grossIncomeUvt,
    required this.grossAssetsUvt,
    required this.ccConsumptionUvt,
    required this.totalPurchasesUvt,
    required this.totalTransfersUvt,
  });

  /// Values arrive as JSON numbers that may be `47065.00` or `49799`, so every
  /// field is read as `num`.
  factory TaxThresholds.fromJson(Map<String, dynamic> json) => TaxThresholds(
    uvtValue: (json['uvt_value'] as num).toDouble(),
    grossIncomeUvt: (json['gross_income_uvt'] as num).toDouble(),
    grossAssetsUvt: (json['gross_assets_uvt'] as num).toDouble(),
    ccConsumptionUvt: (json['cc_consumption_uvt'] as num).toDouble(),
    totalPurchasesUvt: (json['total_purchases_uvt'] as num).toDouble(),
    totalTransfersUvt: (json['total_transfers_uvt'] as num).toDouble(),
  );

  final double uvtValue;
  final double grossIncomeUvt;
  final double grossAssetsUvt;
  final double ccConsumptionUvt;
  final double totalPurchasesUvt;
  final double totalTransfersUvt;
}

/// The `fz_tax_aggregates(year)` snapshot: the five yearly figures, the
/// thresholds of the year (already with the server-side fallback applied) and
/// the caller's custom UVT, all read in one consistent call.
class TaxAggregates {
  const TaxAggregates({
    required this.year,
    required this.grossIncome,
    required this.grossAssets,
    required this.ccConsumption,
    required this.totalPurchases,
    required this.movements,
    required this.thresholds,
    this.customUvtValue,
  });

  factory TaxAggregates.fromJson(Map<String, dynamic> json) {
    final custom = json['custom_uvt_value'];
    return TaxAggregates(
      year: (json['year'] as num).toInt(),
      grossIncome: (json['gross_income'] as num).toDouble(),
      grossAssets: (json['gross_assets'] as num).toDouble(),
      ccConsumption: (json['cc_consumption'] as num).toDouble(),
      totalPurchases: (json['total_purchases'] as num).toDouble(),
      movements: (json['movements'] as num).toDouble(),
      thresholds: TaxThresholds.fromJson(
        Map<String, dynamic>.from(json['thresholds'] as Map),
      ),
      customUvtValue: custom == null ? null : (custom as num).toDouble(),
    );
  }

  final int year;
  final double grossIncome;
  final double grossAssets;
  final double ccConsumption;
  final double totalPurchases;
  final double movements;
  final TaxThresholds thresholds;

  /// The caller's stored override for [year], or null.
  final double? customUvtValue;
}
