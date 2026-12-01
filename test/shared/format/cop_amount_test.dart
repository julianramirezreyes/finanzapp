import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('whole pesos get thousand dots and drop a trailing .0', () {
    expect(formatCopInput('109900'), '109.900');
    expect(formatCopInput('109900.0'), '109.900');
    expect(formatCopValue(109900.0), '109.900');
    expect(formatCopValue(0), '0');
  });

  test('dots are thousands and a dart .0 is not an extra digit', () {
    expect(parseCopInput('109.900'), 109900);
    expect(parseCopInput('200.000'), 200000);
    expect(parseCopInput('109900.0'), 109900);
    expect(parseCopInput('109900'), 109900);
    expect(parseCopInput(''), isNull);
  });

  test('backspace on a thousand dot deletes the digit before it', () {
    final edited = applyCopAmountEdit(
      previous: '109.900',
      previousCursor: 4,
      incoming: '109900',
      incomingCursor: 3,
    );
    expect(edited.text, '10.900');
  });
}
