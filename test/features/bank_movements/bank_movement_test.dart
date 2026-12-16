import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement_filters.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

const nequi = 'nequi';
const bancolombia = 'bancolombia';
const billetera = 'billetera';
const cardNequi = 'card-nequi';
const cardBancolombia = 'card-bancolombia';

var _seq = 0;

Transaction tx({
  String? id,
  String account = nequi,
  double amount = 1000,
  String type = 'expense',
  String category = 'Mercado',
  String description = '',
  DateTime? date,
  String? destination,
  String? pocket,
  String? card,
  bool paidWithCard = false,
  String context = 'personal',
}) {
  _seq++;
  return Transaction(
    id: id ?? 'tx$_seq',
    accountId: account,
    amount: amount,
    type: type,
    category: category,
    description: description,
    date: date ?? DateTime.utc(2026, 12, 10, 15),
    context: context,
    destinationAccountId: destination,
    pocketId: pocket,
    userId: '',
    paidWithCreditCard: paidWithCard,
    vaultCardId: card,
  );
}

const ctx = BankContext(
  bankId: nequi,
  accountNames: {
    nequi: 'Nequi',
    bancolombia: 'Bancolombia',
    billetera: 'Billetera',
  },
  pocketNames: {'p1': 'Viaje'},
  cardNames: {cardNequi: 'Mastercard Nequi'},
  cardOwnerById: {cardNequi: nequi, cardBancolombia: bancolombia},
);

BankMovement mv(Transaction t) => toBankMovement(t, ctx)!;

void main() {
  group('belongsToBank / toBankMovement', () {
    test('income on the bank is an inflow', () {
      final m = mv(tx(type: 'income', category: 'Salario', amount: 500));
      expect(m.flow, BankMovementFlow.inflow);
      expect(m.kind, BankMovementKind.income);
      expect(m.sourceLabel, 'Cuenta');
      expect(m.signedAmount, 500);
    });

    test('expense on the bank is an outflow', () {
      final m = mv(tx(amount: 200));
      expect(m.flow, BankMovementFlow.outflow);
      expect(m.kind, BankMovementKind.expense);
      expect(m.signedAmount, -200);
    });

    test('unrelated movement of another bank is excluded', () {
      expect(toBankMovement(tx(account: bancolombia), ctx), isNull);
      expect(
        toBankMovement(
          tx(account: bancolombia, type: 'transfer', destination: billetera),
          ctx,
        ),
        isNull,
      );
    });

    test('transfer sent from the bank is an outflow with destination', () {
      final m = mv(
        tx(
          type: 'transfer',
          destination: bancolombia,
          category: 'Transferencia',
        ),
      );
      expect(m.flow, BankMovementFlow.outflow);
      expect(m.kind, BankMovementKind.transfer);
      expect(m.counterpartyLabel, 'Bancolombia');
    });

    test('transfer received by the bank is an inflow with origin', () {
      final m = mv(
        tx(
          account: bancolombia,
          type: 'transfer',
          destination: nequi,
          category: 'Transferencia',
        ),
      );
      expect(m.flow, BankMovementFlow.inflow);
      expect(m.kind, BankMovementKind.transfer);
      expect(m.counterpartyLabel, 'Bancolombia');
      expect(m.isIncomingTransfer, isTrue);
    });

    test('purchase with a credit card of the bank is a card purchase', () {
      final m = mv(tx(card: cardNequi, paidWithCard: true, amount: 300));
      expect(m.flow, BankMovementFlow.cardPurchase);
      expect(m.kind, BankMovementKind.cardPurchase);
      expect(m.sourceLabel, 'Tarjeta Mastercard Nequi');
      expect(m.signedAmount, 0);
    });

    test('card of the bank paid from the bank itself is an outflow', () {
      final m = mv(tx(card: cardNequi, category: 'Pago Tarjeta', amount: 900));
      expect(m.kind, BankMovementKind.cardPayment);
      expect(m.flow, BankMovementFlow.outflow);
    });

    test('card of the bank paid from another bank belongs here, no inflow', () {
      final m = mv(
        tx(
          account: billetera,
          card: cardNequi,
          category: 'Pago Tarjeta',
          amount: 900,
        ),
      );
      expect(m.kind, BankMovementKind.cardPayment);
      expect(m.flow, BankMovementFlow.cardPaymentReceived);
      expect(m.counterpartyLabel, 'Billetera');
    });

    test('paying another bank card from this bank is an outflow', () {
      final m = mv(
        tx(card: cardBancolombia, category: 'Pago Tarjeta', amount: 700),
      );
      expect(m.flow, BankMovementFlow.outflow);
      expect(m.counterpartyLabel, 'Bancolombia');
    });

    test('pocket movement is labelled with the pocket', () {
      final m = mv(tx(pocket: 'p1'));
      expect(m.sourceLabel, 'Bolsillo Viaje');
    });

    test('card advance to the same bank is internal', () {
      final m = mv(tx(type: 'transfer', destination: nequi, card: cardNequi));
      expect(m.flow, BankMovementFlow.internal);
    });

    test('card advance received from another bank card is an inflow', () {
      final m = mv(
        tx(
          account: bancolombia,
          type: 'transfer',
          destination: nequi,
          card: cardBancolombia,
        ),
      );
      expect(m.flow, BankMovementFlow.inflow);
    });
  });

  group('buildBankMovements', () {
    test('dedupes, filters foreign rows and sorts newest first', () {
      final a = tx(id: 'a', date: DateTime.utc(2026, 12, 1));
      final b = tx(id: 'b', date: DateTime.utc(2026, 12, 5));
      final foreign = tx(id: 'c', account: bancolombia);
      final list = buildBankMovements([a, b, a, foreign], ctx);
      expect(list.map((m) => m.id), ['b', 'a']);
    });
  });

  group('totals', () {
    test('card purchase and later card payment are not double counted', () {
      final items = buildBankMovements([
        tx(type: 'income', amount: 1000),
        tx(card: cardNequi, paidWithCard: true, amount: 300),
        tx(card: cardNequi, category: 'Pago Tarjeta', amount: 300),
        tx(amount: 100),
      ], ctx);
      final totals = computeBankMovementTotals(items);
      expect(totals.income, 1000);
      expect(totals.expense, 400); // 300 payment + 100 expense
      expect(totals.cardPurchases, 300);
      expect(totals.net, 600);
      expect(totals.count, 4);
    });

    test('transfers in/out count once; internal moves count nowhere', () {
      final items = buildBankMovements([
        tx(type: 'transfer', destination: bancolombia, amount: 50),
        tx(
          account: bancolombia,
          type: 'transfer',
          destination: nequi,
          amount: 80,
        ),
        tx(type: 'transfer', destination: nequi, card: cardNequi, amount: 20),
        tx(
          account: billetera,
          card: cardNequi,
          category: 'Pago Tarjeta',
          amount: 999,
        ),
      ], ctx);
      final totals = computeBankMovementTotals(items);
      expect(totals.income, 80);
      expect(totals.expense, 50);
      expect(totals.count, 4);
    });
  });

  group('filters', () {
    final now = DateTime.utc(2026, 12, 16, 17); // 12:00 Bogota
    final movements = buildBankMovements([
      tx(id: 'inc', type: 'income', amount: 10, description: 'Nómina'),
      tx(id: 'exp', amount: 20, category: 'Gasolina'),
      tx(id: 'tr', type: 'transfer', destination: bancolombia, amount: 30),
      tx(id: 'cc', card: cardNequi, paidWithCard: true, amount: 40),
      tx(id: 'pk', pocket: 'p1', amount: 50, description: 'Café'),
      tx(id: 'nov', amount: 60, date: DateTime.utc(2026, 11, 20, 15)),
      // 2026-12-01 02:00 UTC == 2026-11-30 21:00 Bogota
      tx(id: 'edge', amount: 70, date: DateTime.utc(2026, 12, 1, 2)),
    ], ctx);

    List<String> ids(BankMovementFilter f) => applyBankMovementFilter(
      movements,
      f,
      now: now,
    ).map((m) => m.id).toList();

    test('by type', () {
      expect(
        ids(const BankMovementFilter(type: BankMovementTypeFilter.income)),
        ['inc'],
      );
      expect(
        ids(const BankMovementFilter(type: BankMovementTypeFilter.transfer)),
        ['tr'],
      );
      expect(ids(const BankMovementFilter(type: BankMovementTypeFilter.card)), [
        'cc',
      ]);
      expect(
        ids(const BankMovementFilter(type: BankMovementTypeFilter.expense)),
        unorderedEquals(['exp', 'pk', 'nov', 'edge']),
      );
    });

    test('by source: pocket, card, main account', () {
      expect(ids(const BankMovementFilter(source: PocketSource('p1'))), ['pk']);
      expect(ids(const BankMovementFilter(source: CardSource(cardNequi))), [
        'cc',
      ]);
      final main = ids(const BankMovementFilter(source: MainAccountSource()));
      expect(main, isNot(contains('pk')));
      expect(main, isNot(contains('cc')));
      expect(main, contains('exp'));
    });

    test('this month uses Bogota calendar boundaries', () {
      final result = ids(
        const BankMovementFilter(period: BankPeriodPreset.thisMonth),
      );
      expect(result, isNot(contains('nov')));
      expect(result, isNot(contains('edge')));
      expect(result, contains('exp'));
    });

    test('last month includes the Bogota Nov 30 evening movement', () {
      final result = ids(
        const BankMovementFilter(period: BankPeriodPreset.lastMonth),
      );
      expect(result, containsAll(['nov', 'edge']));
      expect(result, isNot(contains('exp')));
    });

    test('custom range is inclusive on both local days', () {
      final result = ids(
        BankMovementFilter(
          period: BankPeriodPreset.custom,
          from: DateTime(2026, 11, 30),
          to: DateTime(2026, 11, 30),
        ),
      );
      expect(result, ['edge']);
    });

    test('search ignores accents and case, matches all words', () {
      expect(ids(const BankMovementFilter(query: 'NOMINA')), ['inc']);
      expect(ids(const BankMovementFilter(query: 'cafe')), ['pk']);
      expect(ids(const BankMovementFilter(query: 'viaje')), ['pk']);
      expect(ids(const BankMovementFilter(query: 'bancolombia')), ['tr']);
      expect(ids(const BankMovementFilter(query: 'nada aqui')), isEmpty);
    });

    test('isActive', () {
      expect(const BankMovementFilter().isActive, isFalse);
      expect(const BankMovementFilter(query: '  ').isActive, isFalse);
      expect(const BankMovementFilter(query: 'x').isActive, isTrue);
    });
  });

  group('grouping by day', () {
    test('groups by Bogota day and computes daily net', () {
      final movements = buildBankMovements([
        tx(
          id: 'a',
          type: 'income',
          amount: 100,
          date: DateTime.utc(2026, 12, 16, 15),
        ),
        tx(id: 'b', amount: 30, date: DateTime.utc(2026, 12, 16, 14)),
        // 03:00 UTC Dec 16 == 22:00 Bogota Dec 15
        tx(id: 'c', amount: 10, date: DateTime.utc(2026, 12, 16, 3)),
      ], ctx);
      final groups = groupBankMovementsByDay(movements);
      expect(groups.length, 2);
      expect(groups[0].day, DateTime.utc(2026, 12, 16));
      expect(groups[0].movements.map((m) => m.id), ['a', 'b']);
      expect(groups[0].net, 70);
      expect(groups[1].day, DateTime.utc(2026, 12, 15));
      expect(groups[1].movements.map((m) => m.id), ['c']);
    });
  });
}
