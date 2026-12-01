/// Money added after the purchase, such as replacement fans on a PC.
class TradeInvestment {
  final String id;
  final String note;
  final double amount;
  final DateTime investedOn;

  const TradeInvestment({
    required this.id,
    required this.note,
    required this.amount,
    required this.investedOn,
  });

  factory TradeInvestment.fromJson(Map<String, dynamic> json) {
    return TradeInvestment(
      id: json['id'] as String,
      note: json['note'] as String,
      amount: (json['amount'] as num).toDouble(),
      investedOn: DateTime.parse(json['invested_on'] as String),
    );
  }
}

/// A product the caller bought to resell. [salePrice] and [soldOn] are both
/// set once it is sold. [cost] may be 0 when the product is a piece of a combo.
/// [investments] are extra costs added later and count toward what was paid.
class TradeItem {
  final String id;
  final String name;
  final double cost;
  final DateTime purchasedOn;
  final DateTime? soldOn;
  final double? salePrice;
  final String description;
  final List<TradeInvestment> investments;

  /// `COP` or `USD`. [cost] is always pesos. When this is `USD`, [amountUsd]
  /// is the number that was typed and [fxRate] is the pesos per dollar used
  /// that day.
  final String currency;
  final double? amountUsd;
  final double? fxRate;

  const TradeItem({
    required this.id,
    required this.name,
    required this.cost,
    required this.purchasedOn,
    this.soldOn,
    this.salePrice,
    this.description = '',
    this.investments = const [],
    this.currency = 'COP',
    this.amountUsd,
    this.fxRate,
  });

  bool get isSold => soldOn != null && salePrice != null;

  double get invested =>
      investments.fold<double>(0, (sum, item) => sum + item.amount);

  /// Purchase price plus later investments.
  double get totalCost => cost + invested;

  bool get isUsd => currency == 'USD' && amountUsd != null && fxRate != null;

  /// Sale minus everything paid. Null while the product is still in inventory.
  double? get profit => isSold ? salePrice! - totalCost : null;

  factory TradeItem.fromJson(Map<String, dynamic> json) {
    final rawInvestments = json['investments'];
    return TradeItem(
      id: json['id'] as String,
      name: json['name'] as String,
      cost: (json['cost'] as num).toDouble(),
      purchasedOn: DateTime.parse(json['purchased_on'] as String),
      soldOn: json['sold_on'] == null
          ? null
          : DateTime.parse(json['sold_on'] as String),
      salePrice: (json['sale_price'] as num?)?.toDouble(),
      description: json['description'] as String? ?? '',
      currency: json['currency'] as String? ?? 'COP',
      amountUsd: (json['amount_usd'] as num?)?.toDouble(),
      fxRate: (json['fx_rate'] as num?)?.toDouble(),
      investments: [
        if (rawInvestments is List)
          for (final row in rawInvestments)
            TradeInvestment.fromJson(Map<String, dynamic>.from(row as Map)),
      ],
    );
  }
}

enum TradeListFilter { all, inventory, sold }

class TradeTotals {
  final double spent;
  final double received;
  final double profit;

  /// Simple average of each sold product's margin, `(venta - costo) / costo`.
  /// Products with cost 0 are left out, because that margin is not a percentage.
  final double? averagePercent;

  const TradeTotals({
    required this.spent,
    required this.received,
    required this.profit,
    required this.averagePercent,
  });
}

/// Spent is every purchase cost, including products still in inventory and
/// pieces whose cost is 0. Received is every sale price. Profit is received
/// minus spent, so a combo's cost is not forgotten when its pieces are sold
/// at cost 0.
TradeTotals tradeTotals(List<TradeItem> items) {
  final spent = items.fold<double>(0, (sum, item) => sum + item.totalCost);
  final received = items.fold<double>(
    0,
    (sum, item) => sum + (item.salePrice ?? 0),
  );
  return TradeTotals(
    spent: spent,
    received: received,
    profit: received - spent,
    averagePercent: averageSalePercent(items),
  );
}

/// Margin of selling [sale] after paying [cost]. Null when there is no cost
/// to compare against.
double? profitPercent({required double cost, required double sale}) {
  if (cost <= 0) return null;
  return (sale - cost) / cost * 100;
}

/// Sale price that earns [percent] over [cost]. 10% of 100 is 110.
double? salePriceForPercent({required double cost, required double percent}) {
  if (cost < 0 || percent <= -100) return null;
  return cost * (1 + percent / 100);
}

/// What to pay for something you expect to sell at [targetSale] to keep [percent].
double? purchasePriceForPercent({
  required double targetSale,
  required double percent,
}) {
  if (targetSale < 0 || percent <= -100) return null;
  return targetSale / (1 + percent / 100);
}

/// Average margin of sold products that have a cost. Null when none qualify.
double? averageSalePercent(List<TradeItem> items) {
  final margins = <double>[];
  for (final item in items) {
    if (!item.isSold) continue;
    final margin = profitPercent(cost: item.totalCost, sale: item.salePrice!);
    if (margin != null) margins.add(margin);
  }
  if (margins.isEmpty) return null;
  return margins.fold<double>(0, (sum, margin) => sum + margin) /
      margins.length;
}

String formatTradePercent(double percent) {
  final rounded = (percent * 10).round() / 10;
  if (rounded == rounded.roundToDouble()) return '${rounded.toInt()}%';
  final text = rounded.toStringAsFixed(1).replaceAll('.', ',');
  return '$text%';
}

class TradeNamePart {
  final String text;
  final bool match;

  const TradeNamePart(this.text, this.match);
}

/// Splits [name] so each occurrence of [query] can be highlighted.
List<TradeNamePart> tradeNameParts(String name, String query) {
  final needle = query.trim();
  if (needle.isEmpty || name.isEmpty) {
    return [TradeNamePart(name, false)];
  }
  final lower = name.toLowerCase();
  final target = needle.toLowerCase();
  final parts = <TradeNamePart>[];
  var start = 0;
  while (start < name.length) {
    final index = lower.indexOf(target, start);
    if (index < 0) {
      parts.add(TradeNamePart(name.substring(start), false));
      break;
    }
    if (index > start) {
      parts.add(TradeNamePart(name.substring(start, index), false));
    }
    parts.add(
      TradeNamePart(name.substring(index, index + target.length), true),
    );
    start = index + target.length;
  }
  return parts;
}

/// Inventory first, then newest purchase date.
List<TradeItem> filterTrades(
  List<TradeItem> items, {
  required String query,
  required TradeListFilter filter,
}) {
  final needle = query.trim().toLowerCase();
  final filtered = items.where((item) {
    final matchesStatus = switch (filter) {
      TradeListFilter.all => true,
      TradeListFilter.inventory => !item.isSold,
      TradeListFilter.sold => item.isSold,
    };
    if (!matchesStatus) return false;
    if (needle.isEmpty) return true;
    return item.name.toLowerCase().contains(needle);
  }).toList();
  filtered.sort((a, b) {
    if (a.isSold != b.isSold) return a.isSold ? 1 : -1;
    final byDate = b.purchasedOn.compareTo(a.purchasedOn);
    if (byDate != 0) return byDate;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return filtered;
}

/// Calendar day in America/Bogota (UTC-5, no daylight saving).
DateTime bogotaToday([DateTime? now]) {
  final bogota = (now ?? DateTime.now()).toUtc().subtract(
    const Duration(hours: 5),
  );
  return DateTime(bogota.year, bogota.month, bogota.day);
}

String tradeDateIso(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Parses a pesos amount. Thousands separators are accepted (`2.900.000`).
/// Returns null when the text is empty or not a number.
double? parseTradeAmount(String raw) {
  var text = raw
      .trim()
      .replaceAll(' ', '')
      .replaceAll('\$', '')
      .replaceAll('\u00a0', '');
  if (text.isEmpty) return null;
  final dots = '.'.allMatches(text).length;
  final commas = ','.allMatches(text).length;
  if (dots > 0 && commas > 0) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  } else if (dots > 1) {
    text = text.replaceAll('.', '');
  } else if (commas > 1) {
    text = text.replaceAll(',', '');
  } else if (dots == 1 && RegExp(r'\.\d{3}$').hasMatch(text)) {
    text = text.replaceAll('.', '');
  } else if (commas == 1 && RegExp(r',\d{3}$').hasMatch(text)) {
    text = text.replaceAll(',', '');
  } else if (commas == 1) {
    text = text.replaceAll(',', '.');
  }
  final value = double.tryParse(text);
  if (value == null || value.isNaN) return null;
  return value;
}

/// Pesos for [usd] dollars at [rate] pesos per dollar, rounded to cents.
double copFromUsd({required double usd, required double rate}) {
  return (usd * rate * 100).round() / 100;
}

/// Groups an amount while the person is typing. `399990` becomes `399.990`.
/// A comma is kept as the decimal mark (`399.990,5`). With [decimalDigits],
/// `18.04` and `18,04` both become `18,04`.
String formatTradeAmountInput(String raw, {int decimalDigits = 0}) {
  final prepared = decimalDigits > 0
      ? _normalizeDecimalRaw(raw, decimalDigits)
      : raw;
  final cleaned = prepared
      .replaceAll('.', '')
      .replaceAll(' ', '')
      .replaceAll('\$', '')
      .replaceAll('\u00a0', '');
  final comma = cleaned.indexOf(',');
  var intDigits = (comma >= 0 ? cleaned.substring(0, comma) : cleaned)
      .replaceAll(RegExp(r'[^\d]'), '');
  final decDigits = comma >= 0
      ? cleaned.substring(comma + 1).replaceAll(RegExp(r'[^\d]'), '')
      : null;
  if (intDigits.isEmpty && decDigits == null) return '';
  intDigits = intDigits.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  if (intDigits.isEmpty) intDigits = '0';
  final grouped = _groupThousands(intDigits);
  if (decDigits == null) return grouped;
  return '$grouped,$decDigits';
}

/// Turns a typed dollar or rate into integer digits plus one comma decimal.
String _normalizeDecimalRaw(String raw, int decimalDigits) {
  var text = raw
      .replaceAll(' ', '')
      .replaceAll('\$', '')
      .replaceAll('\u00a0', '');
  if (text.isEmpty) return '';
  final lastComma = text.lastIndexOf(',');
  final lastDot = text.lastIndexOf('.');
  var decAt = -1;
  if (lastComma >= 0 && lastDot >= 0) {
    decAt = lastComma > lastDot ? lastComma : lastDot;
  } else if (lastComma >= 0) {
    final thousands =
        RegExp(r',\d{3}$').hasMatch(text) && ','.allMatches(text).length == 1;
    if (!thousands) decAt = lastComma;
  } else if (lastDot >= 0 &&
      '.'.allMatches(text).length == 1 &&
      RegExp(r'\.\d{0,2}$').hasMatch(text)) {
    decAt = lastDot;
  }
  if (decAt < 0) {
    return text.replaceAll(RegExp(r'[^\d]'), '');
  }
  var decimals = text.substring(decAt + 1).replaceAll(RegExp(r'[^\d]'), '');
  if (decimals.length > decimalDigits) {
    decimals = decimals.substring(0, decimalDigits);
  }
  final ints = text.substring(0, decAt).replaceAll(RegExp(r'[^\d]'), '');
  return '$ints,$decimals';
}

String _groupThousands(String digits) {
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && remaining % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return out.toString();
}

int _tradeAmountUnits(String text, int cursor) {
  final end = cursor.clamp(0, text.length);
  return text.substring(0, end).replaceAll('.', '').length;
}

int _cursorAfterUnits(String formatted, int units) {
  var offset = 0;
  var seen = 0;
  while (offset < formatted.length && seen < units) {
    if (formatted[offset] != '.') seen++;
    offset++;
  }
  return offset;
}

/// Formats [incoming] with thousand dots. If the edit only removed a dot,
/// the digit before that dot is removed too, so backspace still deletes a
/// number instead of getting stuck on the separator.
({String text, int cursor}) applyTradeAmountEdit({
  required String previous,
  required int previousCursor,
  required String incoming,
  required int incomingCursor,
  int decimalDigits = 0,
}) {
  var source = incoming;
  var units = _tradeAmountUnits(incoming, incomingCursor);
  final removedDot =
      previous.length == incoming.length + 1 &&
      previousCursor == incomingCursor + 1 &&
      incomingCursor >= 0 &&
      incomingCursor < previous.length &&
      previous[incomingCursor] == '.' &&
      previous.substring(0, incomingCursor) ==
          incoming.substring(0, incomingCursor) &&
      previous.substring(incomingCursor + 1) ==
          incoming.substring(incomingCursor);
  if (removedDot) {
    final plain = previous.replaceAll('.', '');
    final cut = _tradeAmountUnits(previous, incomingCursor) - 1;
    if (cut >= 0 && cut < plain.length && plain[cut] != ',') {
      source = plain.substring(0, cut) + plain.substring(cut + 1);
      units = cut;
    }
  }
  final text = formatTradeAmountInput(source, decimalDigits: decimalDigits);
  return (text: text, cursor: _cursorAfterUnits(text, units));
}

/// A gain percentage. Accepts `15`, `15%` and `15,5`.
double? parseTradePercent(String raw) {
  final text = raw
      .trim()
      .replaceAll('%', '')
      .replaceAll(' ', '')
      .replaceAll(',', '.');
  if (text.isEmpty || text == '-' || text == '.') return null;
  final value = double.tryParse(text);
  if (value == null || value.isNaN) return null;
  return value;
}
