/// Remaining amount of a saving/investment goal ("Falta").
///
/// Pure logic, same inputs the card uses for its bar and "X / Y" text:
/// `total` is the monthly quota for recurrent goals and the limit amount for
/// accumulative ones; `current` is what is already funded.
class BudgetRemaining {
  /// Whether the "Falta" line should be shown.
  final bool visible;

  /// max(0, total - current).
  final double remaining;

  /// Own share of [remaining] (COP, 0 decimals).
  final double mine;

  /// Partner share; always `remaining - mine` so parts add up exactly.
  final double partner;

  const BudgetRemaining({
    required this.visible,
    required this.remaining,
    required this.mine,
    required this.partner,
  });

  static const hidden = BudgetRemaining(
    visible: false,
    remaining: 0,
    mine: 0,
    partner: 0,
  );
}

/// Visible only for `saving`/`investment` goals that are partially funded
/// (0 < current < total). Never for expenses.
BudgetRemaining computeBudgetRemaining({
  required String type,
  required double total,
  required double current,
  required double splitRatio,
}) {
  if (type != 'saving' && type != 'investment') return BudgetRemaining.hidden;
  if (total <= 0 || current <= 0 || current >= total) {
    return BudgetRemaining.hidden;
  }
  final remaining = total - current;
  final mine = (remaining * splitRatio).roundToDouble();
  return BudgetRemaining(
    visible: true,
    remaining: remaining,
    mine: mine,
    partner: remaining - mine,
  );
}
