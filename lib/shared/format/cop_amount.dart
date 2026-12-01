import 'package:flutter/services.dart';

/// Whole pesos while typing. `109900` and `109900.0` both become `109.900`.
String formatCopInput(String raw) {
  var text = raw
      .replaceAll(' ', '')
      .replaceAll('\$', '')
      .replaceAll('\u00a0', '');
  // `double.toString()` appends a single `.0`. Three zeros are a thousands
  // group (`200.000`), so only one or two trailing zeros are a decimal.
  if (RegExp(r'^-?\d+\.0{1,2}$').hasMatch(text)) {
    text = text.substring(0, text.indexOf('.'));
  }
  var digits = text.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.isEmpty) return '';
  digits = digits.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  if (digits.isEmpty) digits = '0';
  return _groupThousands(digits);
}

/// Whole pesos for a stored amount. Never appends `.0`.
String formatCopValue(num value) {
  if (value.isNaN || value.isInfinite) return '';
  return formatCopInput(value.round().abs().toString());
}

/// Reads a peso field. Dots are thousands (`109.900` → 109900) and a trailing
/// `.0` from `double.toString()` is the same number, not extra digits.
double? parseCopInput(String raw) {
  var text = raw
      .trim()
      .replaceAll(' ', '')
      .replaceAll('\$', '')
      .replaceAll('\u00a0', '');
  if (text.isEmpty || text == '-') return null;
  if (RegExp(r'^-?\d+\.0{1,2}$').hasMatch(text)) {
    text = text.substring(0, text.lastIndexOf('.'));
  }
  final dots = '.'.allMatches(text).length;
  if (dots > 1 || (dots == 1 && RegExp(r'\.\d{3}$').hasMatch(text))) {
    text = text.replaceAll('.', '');
  }
  text = text.replaceAll(',', '.');
  final value = double.tryParse(text);
  if (value == null || value.isNaN || value.isInfinite) return null;
  return value;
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

int _digitCount(String text, int cursor) {
  final end = cursor < 0 ? text.length : cursor.clamp(0, text.length);
  return RegExp(r'\d').allMatches(text.substring(0, end)).length;
}

int _cursorAfterDigits(String formatted, int digits) {
  var offset = 0;
  var seen = 0;
  while (offset < formatted.length && seen < digits) {
    if (RegExp(r'\d').hasMatch(formatted[offset])) seen++;
    offset++;
  }
  return offset;
}

/// Formats [incoming] with thousand dots. Backspace on a dot also deletes the
/// digit before it, so the cursor does not get stuck on the separator.
({String text, int cursor}) applyCopAmountEdit({
  required String previous,
  required int previousCursor,
  required String incoming,
  required int incomingCursor,
}) {
  var source = incoming;
  var units = _digitCount(incoming, incomingCursor);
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
    final plain = previous.replaceAll(RegExp(r'[^\d]'), '');
    final cut = _digitCount(previous, incomingCursor) - 1;
    if (cut >= 0 && cut < plain.length) {
      source = plain.substring(0, cut) + plain.substring(cut + 1);
      units = cut;
    }
  }
  final text = formatCopInput(source);
  return (text: text, cursor: _cursorAfterDigits(text, units));
}

class CopAmountFormatter extends TextInputFormatter {
  const CopAmountFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final edited = applyCopAmountEdit(
      previous: oldValue.text,
      previousCursor: oldValue.selection.baseOffset,
      incoming: newValue.text,
      incomingCursor: newValue.selection.baseOffset,
    );
    return TextEditingValue(
      text: edited.text,
      selection: TextSelection.collapsed(offset: edited.cursor),
    );
  }
}
