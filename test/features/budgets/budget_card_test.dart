import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_type_style.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/budget_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// es_CO currency formats as "200.000 $" using a non-breaking space (U+00A0)
/// between the amount and the symbol, so matchers must use  .
const String _nb = ' ';

Future<void> _pumpCard(WidgetTester tester, Budget budget) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BudgetCard(budget: budget, currentAmount: budget.currentAmount),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  goalBadgeAndRemainingTests();
  testWidgets(
    'E8 — acumulativa expense: progreso contra el TOTAL (limitAmount), no la cuota',
    (tester) async {
      final budget = Budget(
        id: 'b1',
        userId: 'u1',
        category: 'Viaje',
        limitAmount: 600000, // total
        period: 'monthly',
        type: 'expense',
        isRecurrent: false,
        months: 6,
        monthlyQuota: 100000,
        currentAmount: 300000,
      );

      await _pumpCard(tester, budget);

      // Header "300.000 $ / 600.000 $" contra el total, no contra la cuota 100.000.
      expect(
        find.textContaining('300.000$_nb\$ / 600.000$_nb\$'),
        findsOneWidget,
      );
      // Progreso 50%.
      expect(find.text('50%'), findsOneWidget);
      // Label de tipo acumulativo.
      expect(find.text('Meta (6 meses)'), findsOneWidget);
      expect(find.textContaining('Al mes: 100.000$_nb\$'), findsOneWidget);
    },
  );

  testWidgets(
    'E8b — acumulativa saving: objetivo == limitAmount (no targetAmount divergente)',
    (tester) async {
      final budget = Budget(
        id: 'b2',
        userId: 'u1',
        category: 'Fondo',
        limitAmount: 800000,
        period: 'monthly',
        type: 'saving',
        isRecurrent: false,
        months: 4,
        monthlyQuota: 200000,
        targetAmount: 800000,
        currentAmount: 400000,
      );

      await _pumpCard(tester, budget);

      expect(
        find.textContaining('400.000$_nb\$ / 800.000$_nb\$'),
        findsOneWidget,
      );
      expect(find.text('50%'), findsOneWidget);
    },
  );

  testWidgets(
    'E9 — recurrente: progreso contra la cuota mensual (sin cambio)',
    (tester) async {
      final budget = Budget(
        id: 'b3',
        userId: 'u1',
        category: 'Arriendo',
        limitAmount: 200000,
        period: 'monthly',
        type: 'expense',
        isRecurrent: true,
        months: 1,
        monthlyQuota: 200000,
        currentAmount: 100000,
      );

      await _pumpCard(tester, budget);

      expect(
        find.textContaining('100.000$_nb\$ / 200.000$_nb\$'),
        findsOneWidget,
      );
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('Fijo Mensual'), findsOneWidget);
      expect(find.textContaining('Al mes:'), findsNothing);
    },
  );

  testWidgets(
    'meta de hogar muestra el total y el aporte mensual de cada uno',
    (tester) async {
      final budget = Budget(
        id: 'b4',
        userId: 'u1',
        category: 'Xbox y Tv 4k',
        limitAmount: 6000000,
        period: 'monthly',
        type: 'expense',
        isRecurrent: false,
        months: 12,
        monthlyQuota: 500000,
        currentAmount: 0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BudgetCard(
              budget: budget,
              currentAmount: 0,
              showSplit: true,
              splitRatio: 3671480 / 6000000,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Tú: 3.671.480$_nb\$ | Pareja: 2.328.520$_nb\$'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Al mes: Tú: 305.957$_nb\$ | Pareja: 194.043$_nb\$',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('fijo mensual no repite una línea de aporte al mes', (
    tester,
  ) async {
    final budget = Budget(
      id: 'b5',
      userId: 'u1',
      category: 'Internet',
      limitAmount: 100000,
      period: 'monthly',
      type: 'expense',
      isRecurrent: true,
      months: 1,
      monthlyQuota: 100000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BudgetCard(
            budget: budget,
            currentAmount: 0,
            showSplit: true,
            splitRatio: 0.6,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Al mes:'), findsNothing);
  });
}

Budget _goal({
  required String type,
  bool recurrent = false,
  double limit = 2216000,
  double quota = 2216000,
  double current = 1108000,
}) => Budget(
  id: 'g',
  userId: 'u1',
  category: 'Meta',
  limitAmount: limit,
  period: 'monthly',
  type: type,
  isRecurrent: recurrent,
  months: 6,
  monthlyQuota: quota,
  currentAmount: current,
);

Future<void> _pumpSplit(
  WidgetTester tester,
  Budget b, {
  bool split = true,
  double ratio = 0.613,
  double width = 400,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: width,
          child: BudgetCard(
            budget: b,
            currentAmount: b.currentAmount,
            showSplit: split,
            splitRatio: ratio,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void goalBadgeAndRemainingTests() {
  group('tipo de meta', () {
    for (final e in {
      'expense': 'Gasto',
      'saving': 'Ahorro',
      'investment': 'Inversión',
    }.entries) {
      testWidgets('muestra el badge ${e.value}', (tester) async {
        await _pumpSplit(tester, _goal(type: e.key), split: false);
        expect(find.text(e.value), findsOneWidget);
        expect(
          find.byTooltip(BudgetTypeStyle.of(e.key).tooltip),
          findsOneWidget,
        );
      });
    }

    testWidgets('no desborda en ancho estrecho', (tester) async {
      await _pumpSplit(tester, _goal(type: 'investment'), width: 280);
      expect(tester.takeException(), isNull);
    });
  });

  group('Falta', () {
    testWidgets('Hogar acumulativa: total y por persona', (tester) async {
      await _pumpSplit(tester, _goal(type: 'saving'));
      // 1.108.000 * 0.613 = 679.204 ; pareja 428.796
      expect(
        find.text(
          'Falta: 1.108.000$_nb\$ | Tú: 679.204$_nb\$ | Pareja: 428.796$_nb\$',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Hogar recurrente usa la cuota como total', (tester) async {
      await _pumpSplit(
        tester,
        _goal(
          type: 'investment',
          recurrent: true,
          quota: 200000,
          current: 50000,
        ),
        ratio: 0.5,
      );
      expect(
        find.text(
          'Falta: 150.000$_nb\$ | Tú: 75.000$_nb\$ | Pareja: 75.000$_nb\$',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Personal: solo el total', (tester) async {
      await _pumpSplit(tester, _goal(type: 'saving'), split: false);
      expect(find.text('Falta: 1.108.000$_nb\$'), findsOneWidget);
    });

    testWidgets('oculto en gasto, 0% y 100%', (tester) async {
      await _pumpSplit(tester, _goal(type: 'expense'));
      expect(find.textContaining('Falta'), findsNothing);
      await _pumpSplit(tester, _goal(type: 'saving', current: 0));
      expect(find.textContaining('Falta'), findsNothing);
      await _pumpSplit(tester, _goal(type: 'saving', current: 2216000));
      expect(find.textContaining('Falta'), findsNothing);
    });
  });
}
