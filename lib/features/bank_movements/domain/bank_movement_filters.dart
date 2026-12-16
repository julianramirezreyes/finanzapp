import 'bank_movement.dart';

enum BankMovementTypeFilter { all, income, expense, transfer, card }

/// Where inside the bank a movement belongs (filter by account / pocket / card).
sealed class BankSourceFilter {
  const BankSourceFilter();
}

class AllSources extends BankSourceFilter {
  const AllSources();
  @override
  bool operator ==(Object other) => other is AllSources;
  @override
  int get hashCode => 0;
}

/// Movements of the bank account itself (no pocket, no credit card).
class MainAccountSource extends BankSourceFilter {
  const MainAccountSource();
  @override
  bool operator ==(Object other) => other is MainAccountSource;
  @override
  int get hashCode => 1;
}

class PocketSource extends BankSourceFilter {
  const PocketSource(this.pocketId);
  final String pocketId;
  @override
  bool operator ==(Object other) =>
      other is PocketSource && other.pocketId == pocketId;
  @override
  int get hashCode => Object.hash(2, pocketId);
}

class CardSource extends BankSourceFilter {
  const CardSource(this.cardId);
  final String cardId;
  @override
  bool operator ==(Object other) =>
      other is CardSource && other.cardId == cardId;
  @override
  int get hashCode => Object.hash(3, cardId);
}

enum BankPeriodPreset { all, thisMonth, lastMonth, custom }

class BankMovementFilter {
  const BankMovementFilter({
    this.type = BankMovementTypeFilter.all,
    this.source = const AllSources(),
    this.period = BankPeriodPreset.all,
    this.from,
    this.to,
    this.query = '',
  });

  final BankMovementTypeFilter type;
  final BankSourceFilter source;
  final BankPeriodPreset period;

  /// Inclusive local-day bounds for [BankPeriodPreset.custom].
  final DateTime? from;
  final DateTime? to;
  final String query;

  bool get isActive =>
      type != BankMovementTypeFilter.all ||
      source != const AllSources() ||
      period != BankPeriodPreset.all ||
      query.trim().isNotEmpty;

  BankMovementFilter copyWith({
    BankMovementTypeFilter? type,
    BankSourceFilter? source,
    BankPeriodPreset? period,
    DateTime? from,
    DateTime? to,
    bool clearRange = false,
    String? query,
  }) {
    return BankMovementFilter(
      type: type ?? this.type,
      source: source ?? this.source,
      period: period ?? this.period,
      from: clearRange ? null : (from ?? this.from),
      to: clearRange ? null : (to ?? this.to),
      query: query ?? this.query,
    );
  }
}

/// Colombia has no DST: Bogota is always UTC-5.
const Duration kBogotaOffset = Duration(hours: -5);

/// The wall-clock date/time in Bogota for [instant]. Returned as a UTC
/// DateTime whose fields read as Bogota local time.
DateTime bogotaTime(DateTime instant) => instant.toUtc().add(kBogotaOffset);

/// Calendar day (Bogota) of [instant], as a date-only UTC DateTime.
DateTime bogotaDay(DateTime instant) {
  final b = bogotaTime(instant);
  return DateTime.utc(b.year, b.month, b.day);
}

/// The [start, end) instant range covered by the period filter, in UTC.
/// Null bounds mean unbounded.
({DateTime? start, DateTime? end}) periodRange(
  BankMovementFilter f, {
  required DateTime now,
}) {
  final today = bogotaTime(now);
  DateTime bogotaMidnightUtc(int y, int m, int d) =>
      DateTime.utc(y, m, d).subtract(kBogotaOffset);
  switch (f.period) {
    case BankPeriodPreset.all:
      return (start: null, end: null);
    case BankPeriodPreset.thisMonth:
      final nextY = today.month == 12 ? today.year + 1 : today.year;
      final nextM = today.month == 12 ? 1 : today.month + 1;
      return (
        start: bogotaMidnightUtc(today.year, today.month, 1),
        end: bogotaMidnightUtc(nextY, nextM, 1),
      );
    case BankPeriodPreset.lastMonth:
      final prevY = today.month == 1 ? today.year - 1 : today.year;
      final prevM = today.month == 1 ? 12 : today.month - 1;
      return (
        start: bogotaMidnightUtc(prevY, prevM, 1),
        end: bogotaMidnightUtc(today.year, today.month, 1),
      );
    case BankPeriodPreset.custom:
      final from = f.from;
      final to = f.to;
      return (
        start: from == null
            ? null
            : bogotaMidnightUtc(from.year, from.month, from.day),
        end: to == null
            ? null
            : bogotaMidnightUtc(to.year, to.month, to.day + 1),
      );
  }
}

String normalizeSearch(String s) {
  const from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const to = 'aeiouunAEIOUUN';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i].toLowerCase() : ch);
  }
  return b.toString().trim();
}

bool _matchesSource(BankMovement m, BankSourceFilter source) {
  final t = m.transaction;
  switch (source) {
    case AllSources():
      return true;
    case MainAccountSource():
      final card = t.vaultCardId;
      final onCard = card != null && (t.paidWithCreditCard || isCardAdvance(t));
      return t.pocketId == null && !onCard;
    case PocketSource(:final pocketId):
      return t.pocketId == pocketId;
    case CardSource(:final cardId):
      return t.vaultCardId == cardId;
  }
}

bool _matchesType(BankMovement m, BankMovementTypeFilter type) {
  switch (type) {
    case BankMovementTypeFilter.all:
      return true;
    case BankMovementTypeFilter.income:
      return m.kind == BankMovementKind.income;
    case BankMovementTypeFilter.expense:
      return m.kind == BankMovementKind.expense;
    case BankMovementTypeFilter.transfer:
      return m.kind == BankMovementKind.transfer;
    case BankMovementTypeFilter.card:
      return m.kind == BankMovementKind.cardPurchase ||
          m.kind == BankMovementKind.cardPayment;
  }
}

bool _matchesQuery(BankMovement m, String query) {
  final q = normalizeSearch(query);
  if (q.isEmpty) return true;
  final t = m.transaction;
  final haystack = normalizeSearch(
    [
      t.description,
      t.category,
      m.sourceLabel,
      m.counterpartyLabel ?? '',
      t.amount.toStringAsFixed(0),
    ].join(' '),
  );
  return q.split(RegExp(r'\s+')).every(haystack.contains);
}

List<BankMovement> applyBankMovementFilter(
  List<BankMovement> movements,
  BankMovementFilter filter, {
  required DateTime now,
}) {
  final range = periodRange(filter, now: now);
  return movements.where((m) {
    final d = m.date.toUtc();
    if (range.start != null && d.isBefore(range.start!)) return false;
    if (range.end != null && !d.isBefore(range.end!)) return false;
    return _matchesType(m, filter.type) &&
        _matchesSource(m, filter.source) &&
        _matchesQuery(m, filter.query);
  }).toList();
}

class BankMovementTotals {
  const BankMovementTotals({
    required this.income,
    required this.expense,
    required this.cardPurchases,
    required this.count,
  });

  /// Money that entered the bank (income + transfers received + card paid
  /// from another bank). Internal moves are not counted.
  final double income;

  /// Money that left the bank (expenses + transfers sent + card payments
  /// made from this bank). Card purchases are NOT included: they are debt
  /// until the card is paid, and counting both would double count.
  final double expense;

  /// Purchases made with credit cards of this bank (debt generated).
  final double cardPurchases;
  final int count;

  double get net => income - expense;
}

BankMovementTotals computeBankMovementTotals(Iterable<BankMovement> items) {
  var income = 0.0;
  var expense = 0.0;
  var card = 0.0;
  var count = 0;
  for (final m in items) {
    count++;
    switch (m.flow) {
      case BankMovementFlow.inflow:
        income += m.amount;
      case BankMovementFlow.outflow:
        expense += m.amount;
      case BankMovementFlow.cardPurchase:
        card += m.amount;
      case BankMovementFlow.internal:
      case BankMovementFlow.cardPaymentReceived:
        break;
    }
  }
  return BankMovementTotals(
    income: income,
    expense: expense,
    cardPurchases: card,
    count: count,
  );
}

class BankMovementDayGroup {
  BankMovementDayGroup({required this.day, required this.movements});

  /// Bogota calendar day (date-only, UTC fields).
  final DateTime day;
  final List<BankMovement> movements;

  double get net => movements.fold(0, (s, m) => s + m.signedAmount);
}

/// Groups movements (already newest first) by Bogota calendar day.
List<BankMovementDayGroup> groupBankMovementsByDay(
  List<BankMovement> movements,
) {
  final groups = <BankMovementDayGroup>[];
  for (final m in movements) {
    final day = bogotaDay(m.date);
    if (groups.isEmpty || groups.last.day != day) {
      groups.add(BankMovementDayGroup(day: day, movements: [m]));
    } else {
      groups.last.movements.add(m);
    }
  }
  return groups;
}
