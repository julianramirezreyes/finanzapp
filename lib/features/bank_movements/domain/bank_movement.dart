import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';

/// How a movement affects THIS bank, from the bank's point of view.
enum BankMovementFlow {
  /// Money entered the bank (income, transfer received, card advance received).
  inflow,

  /// Money left the bank (expense paid from the bank, transfer sent,
  /// card paid from this bank).
  outflow,

  /// Purchase made with a credit card of this bank: it raises the card debt
  /// and does not touch the bank balance until the card is paid.
  cardPurchase,

  /// Movement inside the bank (pocket deposit/withdraw, card advance to the
  /// same bank).
  internal,

  /// A card of this bank paid from ANOTHER bank: lowers this bank's card debt
  /// but no money enters this bank, so it counts in neither total.
  cardPaymentReceived,
}

/// What kind of movement it is, for the type filter and the icon.
enum BankMovementKind { income, expense, transfer, cardPayment, cardPurchase }

/// Card category used by the server for card payments.
const String kCardPaymentCategory = 'Pago Tarjeta';

/// A transaction as seen from one bank (account + its pockets + its cards).
class BankMovement {
  BankMovement({
    required this.transaction,
    required this.bankId,
    required this.flow,
    required this.kind,
    required this.sourceLabel,
    this.counterpartyLabel,
  });

  final Transaction transaction;
  final String bankId;
  final BankMovementFlow flow;
  final BankMovementKind kind;

  /// Where inside the bank it belongs: "Cuenta", "Bolsillo X", "Tarjeta Y".
  final String sourceLabel;

  /// The other side of a transfer / card payment ("Bancolombia").
  final String? counterpartyLabel;

  String get id => transaction.id;
  double get amount => transaction.amount;
  DateTime get date => transaction.date;

  bool get isIncomingTransfer =>
      transaction.type == 'transfer' &&
      transaction.accountId != bankId &&
      transaction.destinationAccountId == bankId;

  /// Signed effect on the bank's available money (0 for card purchases and
  /// internal moves).
  double get signedAmount => switch (flow) {
    BankMovementFlow.inflow => amount,
    BankMovementFlow.outflow => -amount,
    _ => 0,
  };
}

/// Inputs needed to interpret transactions from one bank's point of view.
class BankContext {
  const BankContext({
    required this.bankId,
    this.accountNames = const {},
    this.pocketNames = const {},
    this.cardNames = const {},
    this.cardOwnerById = const {},
    this.bankIsInvestment = false,
  });

  final String bankId;

  /// account id -> account name (all the user's accounts).
  final Map<String, String> accountNames;

  /// pocket id -> pocket name (pockets of this bank).
  final Map<String, String> pocketNames;

  /// vault card id -> card title (cards of this bank, archived included).
  final Map<String, String> cardNames;

  /// vault card id -> account id that owns the card (all the user's cards).
  final Map<String, String> cardOwnerById;

  /// El banco es una cuenta de inversión: sus bolsillos se llaman
  /// "Inversión X".
  final bool bankIsInvestment;

  /// "Bolsillo" / "Inversión" según el tipo del banco.
  String get pocketNoun => bankIsInvestment ? 'Inversión' : 'Bolsillo';

  Set<String> get cardIds => cardNames.keys.toSet();
}

bool isCardPayment(Transaction t) =>
    t.type == 'expense' &&
    t.category == kCardPaymentCategory &&
    t.vaultCardId != null &&
    !t.paidWithCreditCard;

bool isCardAdvance(Transaction t) =>
    t.type == 'transfer' && t.vaultCardId != null && t.pocketId == null;

/// Whether [t] belongs to the bank: recorded on it, received by it, or tied
/// to one of its cards (e.g. a card payment made from another bank).
bool belongsToBank(Transaction t, BankContext ctx) {
  if (t.accountId == ctx.bankId) return true;
  if (t.destinationAccountId == ctx.bankId) return true;
  final card = t.vaultCardId;
  return card != null && ctx.cardNames.containsKey(card);
}

/// Interprets [t] from the bank's point of view. Returns null when [t] does
/// not belong to the bank.
BankMovement? toBankMovement(Transaction t, BankContext ctx) {
  if (!belongsToBank(t, ctx)) return null;
  final bank = ctx.bankId;
  final onBank = t.accountId == bank;
  final toBank = t.destinationAccountId == bank;
  final card = t.vaultCardId;
  final cardHere = card != null && ctx.cardNames.containsKey(card);

  String accountName(String? id) =>
      id == null ? 'Otra cuenta' : (ctx.accountNames[id] ?? 'Otra cuenta');
  String cardName(String? id) =>
      id == null ? 'Tarjeta' : (ctx.cardNames[id] ?? 'Tarjeta');

  // Label of where inside the bank the movement lives.
  String sourceLabel;
  if (t.pocketId != null && ctx.pocketNames.containsKey(t.pocketId)) {
    sourceLabel = '${ctx.pocketNoun} ${ctx.pocketNames[t.pocketId]}';
  } else if (cardHere && (t.paidWithCreditCard || isCardPayment(t))) {
    sourceLabel = 'Tarjeta ${cardName(card)}';
  } else if (onBank) {
    sourceLabel = 'Cuenta';
  } else if (cardHere) {
    sourceLabel = 'Tarjeta ${cardName(card)}';
  } else {
    sourceLabel = 'Cuenta';
  }

  BankMovementFlow flow;
  BankMovementKind kind;
  String? counterparty;

  if (isCardPayment(t)) {
    kind = BankMovementKind.cardPayment;
    if (onBank && cardHere) {
      // Paid with this bank's own money: leaves the balance, lowers the debt.
      flow = BankMovementFlow.outflow;
      counterparty = cardName(card);
    } else if (onBank) {
      // This bank paid a card of another bank.
      flow = BankMovementFlow.outflow;
      final owner = ctx.cardOwnerById[card];
      counterparty = owner == null ? 'Tarjeta' : accountName(owner);
    } else {
      // A card of this bank was paid from another bank.
      flow = BankMovementFlow.cardPaymentReceived;
      counterparty = accountName(t.accountId);
      sourceLabel = 'Tarjeta ${cardName(card)}';
    }
  } else if (t.type == 'transfer') {
    kind = BankMovementKind.transfer;
    if (isCardAdvance(t)) {
      if (onBank && toBank) {
        flow = BankMovementFlow.internal;
      } else if (toBank) {
        flow = BankMovementFlow.inflow;
        counterparty = 'Avance ${cardHere ? cardName(card) : 'tarjeta'}';
      } else {
        flow = BankMovementFlow.cardPurchase;
        counterparty = accountName(t.destinationAccountId);
        sourceLabel = 'Tarjeta ${cardName(card)}';
      }
    } else if (onBank && toBank) {
      flow = BankMovementFlow.internal;
    } else if (onBank && t.pocketId != null && t.destinationAccountId == null) {
      flow = BankMovementFlow.internal;
    } else if (onBank) {
      flow = BankMovementFlow.outflow;
      counterparty = accountName(t.destinationAccountId);
    } else {
      flow = BankMovementFlow.inflow;
      counterparty = accountName(t.accountId);
    }
  } else if (t.type == 'income') {
    kind = BankMovementKind.income;
    flow = BankMovementFlow.inflow;
  } else {
    // expense
    if (t.paidWithCreditCard) {
      kind = BankMovementKind.cardPurchase;
      flow = BankMovementFlow.cardPurchase;
    } else {
      kind = BankMovementKind.expense;
      flow = BankMovementFlow.outflow;
    }
  }

  return BankMovement(
    transaction: t,
    bankId: bank,
    flow: flow,
    kind: kind,
    sourceLabel: sourceLabel,
    counterpartyLabel: counterparty,
  );
}

/// All movements of the bank, newest first (stable by id).
List<BankMovement> buildBankMovements(
  Iterable<Transaction> transactions,
  BankContext ctx,
) {
  final seen = <String>{};
  final result = <BankMovement>[];
  for (final t in transactions) {
    if (!seen.add(t.id)) continue;
    final m = toBankMovement(t, ctx);
    if (m != null) result.add(m);
  }
  result.sort((a, b) {
    final c = b.date.compareTo(a.date);
    return c != 0 ? c : b.id.compareTo(a.id);
  });
  return result;
}
