/// Moneda en la que se expresa un precio o un dividendo.
enum DividendCurrency {
  cop('COP'),
  usd('USD');

  const DividendCurrency(this.label);

  final String label;

  static DividendCurrency fromName(String? value) => DividendCurrency.values
      .firstWhere((c) => c.name == value, orElse: () => DividendCurrency.cop);
}

/// Frecuencia con la que la empresa paga el dividendo.
enum DividendFrequency {
  mensual('Mensual', 12),
  trimestral('Trimestral', 4),
  semestral('Semestral', 2),
  anual('Anual', 1),

  /// Pago único o irregular: se asume un pago al año.
  unico('Pago único / irregular', 1);

  const DividendFrequency(this.label, this.paymentsPerYear);

  final String label;
  final int paymentsPerYear;

  static DividendFrequency fromName(String? value) =>
      DividendFrequency.values.firstWhere(
        (f) => f.name == value,
        orElse: () => DividendFrequency.anual,
      );
}

/// Una empresa/acción que el usuario quiere comparar.
class DividendOption {
  const DividendOption({
    required this.id,
    required this.name,
    required this.price,
    required this.priceCurrency,
    required this.dividendPerPayment,
    required this.dividendCurrency,
    required this.frequency,
    this.withholdingPercent = 0,
  });

  final String id;

  /// Nombre o ticker (ej. "GEB", "NVDACO").
  final String name;

  /// Precio actual de una acción, en [priceCurrency].
  final double price;
  final DividendCurrency priceCurrency;

  /// Dividendo por acción en CADA pago, en [dividendCurrency].
  final double dividendPerPayment;
  final DividendCurrency dividendCurrency;
  final DividendFrequency frequency;

  /// Porcentaje de retención sobre el dividendo (0–100).
  final double withholdingPercent;

  DividendOption copyWith({
    String? name,
    double? price,
    DividendCurrency? priceCurrency,
    double? dividendPerPayment,
    DividendCurrency? dividendCurrency,
    DividendFrequency? frequency,
    double? withholdingPercent,
  }) {
    return DividendOption(
      id: id,
      name: name ?? this.name,
      price: price ?? this.price,
      priceCurrency: priceCurrency ?? this.priceCurrency,
      dividendPerPayment: dividendPerPayment ?? this.dividendPerPayment,
      dividendCurrency: dividendCurrency ?? this.dividendCurrency,
      frequency: frequency ?? this.frequency,
      withholdingPercent: withholdingPercent ?? this.withholdingPercent,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'price': price,
    'priceCurrency': priceCurrency.name,
    'dividendPerPayment': dividendPerPayment,
    'dividendCurrency': dividendCurrency.name,
    'frequency': frequency.name,
    'withholdingPercent': withholdingPercent,
  };

  factory DividendOption.fromJson(Map<String, dynamic> json) {
    return DividendOption(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      priceCurrency: DividendCurrency.fromName(
        json['priceCurrency'] as String?,
      ),
      dividendPerPayment: (json['dividendPerPayment'] as num?)?.toDouble() ?? 0,
      dividendCurrency: DividendCurrency.fromName(
        json['dividendCurrency'] as String?,
      ),
      frequency: DividendFrequency.fromName(json['frequency'] as String?),
      withholdingPercent: (json['withholdingPercent'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Criterio de orden de la comparación.
enum DividendSort {
  netAnnualIncome('Lo que más genera'),
  yieldPercent('Rendimiento %'),
  name('Nombre');

  const DividendSort(this.label);

  final String label;

  static DividendSort fromName(String? value) => DividendSort.values.firstWhere(
    (s) => s.name == value,
    orElse: () => DividendSort.netAnnualIncome,
  );
}

/// Estado completo del comparador (lo que se guarda en el dispositivo).
class DividendComparatorState {
  const DividendComparatorState({
    this.amountToInvest = 0,
    this.usdRate = 0,
    this.sort = DividendSort.netAnnualIncome,
    this.options = const [],
  });

  /// Monto a invertir en COP.
  final double amountToInvest;

  /// Tasa del dólar en COP por USD.
  final double usdRate;
  final DividendSort sort;
  final List<DividendOption> options;

  DividendComparatorState copyWith({
    double? amountToInvest,
    double? usdRate,
    DividendSort? sort,
    List<DividendOption>? options,
  }) {
    return DividendComparatorState(
      amountToInvest: amountToInvest ?? this.amountToInvest,
      usdRate: usdRate ?? this.usdRate,
      sort: sort ?? this.sort,
      options: options ?? this.options,
    );
  }

  Map<String, dynamic> toJson() => {
    'amountToInvest': amountToInvest,
    'usdRate': usdRate,
    'sort': sort.name,
    'options': options.map((o) => o.toJson()).toList(),
  };

  factory DividendComparatorState.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'] as List<dynamic>? ?? const [];
    return DividendComparatorState(
      amountToInvest: (json['amountToInvest'] as num?)?.toDouble() ?? 0,
      usdRate: (json['usdRate'] as num?)?.toDouble() ?? 0,
      sort: DividendSort.fromName(json['sort'] as String?),
      options: rawOptions
          .whereType<Map<String, dynamic>>()
          .map(DividendOption.fromJson)
          .toList(),
    );
  }
}
