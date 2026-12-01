import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_plan.dart';
import 'package:flutter_test/flutter_test.dart';

Budget _quota(String type, double monthlyQuota) => Budget(
  id: type,
  userId: 'a',
  category: type,
  limitAmount: monthlyQuota,
  period: 'monthly',
  type: type,
  monthlyQuota: monthlyQuota,
);

void main() {
  test('disponible resta solo la parte de este miembro', () {
    final disponible = personalDisponible(
      isUserA: true,
      incomeA: 6780000,
      incomeB: 3220000,
      householdBudgets: [_quota('investment', 6000000)],
    );

    expect(
      disponible,
      closeTo(6780000 - 6000000 * (6780000 / 10000000), 0.001),
    );
  });

  test('sin hogar el plan es solo la suma de los ingresos extra', () {
    expect(
      personalPlanTotal(disponible: 0, extraIncomes: [800000, 200000]),
      1000000,
    );
  });

  test('el plan suma el disponible y los ingresos extra', () {
    expect(
      personalPlanTotal(disponible: 593556, extraIncomes: [800000, 200000]),
      1593556,
    );
  });
}
