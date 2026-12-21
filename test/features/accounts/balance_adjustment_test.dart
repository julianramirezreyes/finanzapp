import 'package:finanzapp_v2/features/accounts/domain/balance_adjustment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
  });

  group('BalanceAdjustment', () {
    test(
      'Pibank: saldo negativo -935.438 -> 0 registra un ingreso de 935.438',
      () {
        final a = BalanceAdjustment.of(
          currentBalance: -935438,
          targetBalance: 0,
        );
        expect(a.kind, BalanceAdjustmentKind.income);
        expect(a.transactionType, 'income');
        expect(a.amount, 935438);
        expect(a.deltaCents, 93543800);
        expect(a.isNoop, isFalse);
      },
    );

    test('saldo negativo -> positivo suma la distancia completa', () {
      final a = BalanceAdjustment.of(
        currentBalance: -935438,
        targetBalance: 100000,
      );
      expect(a.transactionType, 'income');
      expect(a.amount, 1035438);
    });

    test('saldo positivo -> positivo menor registra un gasto', () {
      final a = BalanceAdjustment.of(
        currentBalance: 500000,
        targetBalance: 120000,
      );
      expect(a.kind, BalanceAdjustmentKind.expense);
      expect(a.transactionType, 'expense');
      expect(a.amount, 380000);
    });

    test('saldo positivo -> 0 registra un gasto por todo el saldo', () {
      final a = BalanceAdjustment.of(currentBalance: 250000, targetBalance: 0);
      expect(a.transactionType, 'expense');
      expect(a.amount, 250000);
    });

    test('saldo positivo -> negativo registra un gasto mayor', () {
      final a = BalanceAdjustment.of(currentBalance: 1000, targetBalance: -500);
      expect(a.transactionType, 'expense');
      expect(a.amount, 1500);
    });

    test('saldos iguales: no-op, sin tipo de transacción', () {
      final a = BalanceAdjustment.of(
        currentBalance: -935438,
        targetBalance: -935438,
      );
      expect(a.kind, BalanceAdjustmentKind.none);
      expect(a.isNoop, isTrue);
      expect(a.transactionType, isNull);
      expect(a.amount, 0);
    });

    test('0 -> 0 también es no-op', () {
      expect(
        BalanceAdjustment.of(currentBalance: 0, targetBalance: 0).isNoop,
        isTrue,
      );
    });

    test(
      'centavos: la diferencia es exacta y deja el saldo en el objetivo',
      () {
        final a = BalanceAdjustment.of(
          currentBalance: 100.10,
          targetBalance: 100.35,
        );
        expect(a.transactionType, 'income');
        expect(a.amount, closeTo(0.25, 1e-9));
        // Simula el trigger: income suma el monto.
        expect(a.currentBalance + a.amount, closeTo(a.targetBalance, 1e-9));
      },
    );

    test('ruido de punto flotante no genera un ajuste fantasma', () {
      final a = BalanceAdjustment.of(
        currentBalance: 0.1 + 0.2,
        targetBalance: 0.3,
      );
      expect(a.isNoop, isTrue);
    });

    test('diferencia de un centavo sí se registra', () {
      final a = BalanceAdjustment.of(currentBalance: 10, targetBalance: 10.01);
      expect(a.transactionType, 'income');
      expect(a.amount, closeTo(0.01, 1e-9));
    });
  });

  group('balanceAdjustmentDescription', () {
    test('sin motivo usa "Ajuste de saldo"', () {
      expect(balanceAdjustmentDescription(null), 'Ajuste de saldo');
      expect(balanceAdjustmentDescription(''), 'Ajuste de saldo');
      expect(balanceAdjustmentDescription('   '), 'Ajuste de saldo');
    });

    test('con motivo agrega " · motivo"', () {
      expect(
        balanceAdjustmentDescription('Rendimientos Pibank'),
        'Ajuste de saldo · Rendimientos Pibank',
      );
      expect(
        balanceAdjustmentDescription('  Rendimientos   Pibank '),
        'Ajuste de saldo · Rendimientos Pibank',
      );
    });
  });

  group('isBalanceAdjustmentCategory', () {
    test('reconoce la categoría sin importar mayúsculas', () {
      expect(isBalanceAdjustmentCategory('Ajuste de saldo'), isTrue);
      expect(isBalanceAdjustmentCategory('ajuste de saldo'), isTrue);
      expect(isBalanceAdjustmentCategory('Mercado'), isFalse);
      expect(isBalanceAdjustmentCategory(null), isFalse);
    });
  });

  group('entrada de saldo con signo', () {
    test('formatSignedCopInput agrupa miles y conserva el signo', () {
      expect(formatSignedCopInput('935438'), '935.438');
      expect(formatSignedCopInput('-935438'), '-935.438');
      expect(formatSignedCopInput('-'), '-');
      expect(formatSignedCopInput('0'), '0');
      expect(formatSignedCopInput(''), '');
      expect(formatSignedCopInput(r'$ 1.234.567'), '1.234.567');
    });

    test('parseSignedCopInput lee positivos, cero y negativos', () {
      expect(parseSignedCopInput('935.438'), 935438);
      expect(parseSignedCopInput('-935.438'), -935438);
      expect(parseSignedCopInput('0'), 0);
      expect(parseSignedCopInput('-0'), 0);
      expect(parseSignedCopInput(''), isNull);
      expect(parseSignedCopInput('-'), isNull);
      expect(parseSignedCopInput('   '), isNull);
    });
  });

  group('formatAdjustmentMoney', () {
    test('pesos enteros como el resto de la app', () {
      expect(formatAdjustmentMoney(-935438), contains('935.438'));
      expect(formatAdjustmentMoney(-935438), startsWith('-'));
      expect(formatAdjustmentMoney(0), contains('0'));
      expect(formatAdjustmentMoney(1234567), contains('1.234.567'));
    });

    test('muestra centavos solo si existen', () {
      expect(formatAdjustmentMoney(1000), isNot(contains(',00')));
      expect(formatAdjustmentMoney(1000.25), contains(',25'));
    });
  });
}
