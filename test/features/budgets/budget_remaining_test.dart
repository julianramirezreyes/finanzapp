import 'package:finanzapp_v2/features/budgets/presentation/budget_remaining.dart';
import 'package:flutter_test/flutter_test.dart';

BudgetRemaining _r({
  String type = 'saving',
  double total = 1000,
  double current = 400,
  double ratio = 0.5,
}) => computeBudgetRemaining(
  type: type,
  total: total,
  current: current,
  splitRatio: ratio,
);

void main() {
  test('saving partially funded: remaining = total - current', () {
    final r = _r(total: 2216000, current: 1108000, ratio: 0.613);
    expect(r.visible, isTrue);
    expect(r.remaining, 1108000);
    expect(r.mine, 679204); // round(1108000 * 0.613)
    expect(r.partner, 428796);
    expect(r.mine + r.partner, r.remaining);
  });

  test('investment is also visible', () {
    expect(_r(type: 'investment').visible, isTrue);
  });

  test('expense and unknown types are hidden', () {
    expect(_r(type: 'expense').visible, isFalse);
    expect(_r(type: 'other').visible, isFalse);
  });

  test('hidden at 0% (current == 0)', () {
    expect(_r(current: 0).visible, isFalse);
  });

  test('hidden at 100% and over 100%', () {
    expect(_r(current: 1000).visible, isFalse);
    expect(_r(current: 1500).visible, isFalse);
    expect(_r(current: 1500).remaining, 0);
  });

  test('hidden when total is 0', () {
    expect(_r(total: 0, current: 0).visible, isFalse);
    expect(_r(total: 0, current: 50).visible, isFalse);
  });

  test('negative current is treated as not started', () {
    expect(_r(current: -5).visible, isFalse);
  });

  test('ratio 0, 1 and 0.5', () {
    final r0 = _r(ratio: 0);
    expect(r0.mine, 0);
    expect(r0.partner, 600);
    final r1 = _r(ratio: 1);
    expect(r1.mine, 600);
    expect(r1.partner, 0);
    final rh = _r(ratio: 0.5);
    expect(rh.mine, 300);
    expect(rh.partner, 300);
  });

  test('rounding: parts always add up exactly', () {
    for (final ratio in [0.613, 0.333, 0.777, 0.5]) {
      for (final current in [1.0, 333.0, 999.0]) {
        final r = _r(total: 1001, current: current, ratio: ratio);
        expect(r.mine + r.partner, r.remaining);
        expect(r.mine, r.mine.roundToDouble());
      }
    }
  });
}
