import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// "Ajuste de saldo": el usuario escribe el saldo REAL que tiene hoy en la
/// cuenta y la app registra la diferencia como un ingreso o un gasto.
///
/// Se guarda como una transacción normal (income/expense) con la categoría
/// [kBalanceAdjustmentCategory], creada por el mismo fz_create_transaction
/// que usa el resto de la app, así el trigger de saldo, RLS y el historial
/// quedan consistentes sin tocar la base de datos.

/// Categoría con la que se guardan los ajustes de saldo.
const String kBalanceAdjustmentCategory = 'Ajuste de saldo';

/// Descripción por defecto del movimiento de ajuste.
const String kBalanceAdjustmentDescription = 'Ajuste de saldo';

/// Los saldos se guardan como NUMERIC(15,2): se trabaja en centavos enteros
/// para que la diferencia sea exacta y el saldo quede EXACTAMENTE en el valor
/// escrito.
int toCents(num value) => (value * 100).round();

enum BalanceAdjustmentKind {
  /// El saldo real es mayor que el registrado: falta sumar (ingreso).
  income,

  /// El saldo real es menor que el registrado: falta restar (gasto).
  expense,

  /// El saldo real coincide con el registrado: no hay nada que ajustar.
  none,
}

class BalanceAdjustment {
  const BalanceAdjustment({
    required this.currentCents,
    required this.targetCents,
  });

  factory BalanceAdjustment.of({
    required double currentBalance,
    required double targetBalance,
  }) => BalanceAdjustment(
    currentCents: toCents(currentBalance),
    targetCents: toCents(targetBalance),
  );

  /// Saldo que registra la app (el que se muestra en el header de la cuenta).
  final int currentCents;

  /// Saldo real escrito por el usuario.
  final int targetCents;

  /// Diferencia con signo: positiva = hay que sumar, negativa = hay que restar.
  int get deltaCents => targetCents - currentCents;

  double get currentBalance => currentCents / 100;
  double get targetBalance => targetCents / 100;

  /// Monto (positivo) del movimiento a registrar.
  double get amount => deltaCents.abs() / 100;

  BalanceAdjustmentKind get kind {
    if (deltaCents > 0) return BalanceAdjustmentKind.income;
    if (deltaCents < 0) return BalanceAdjustmentKind.expense;
    return BalanceAdjustmentKind.none;
  }

  bool get isNoop => kind == BalanceAdjustmentKind.none;

  /// Tipo de transacción a crear ('income' / 'expense'), o null si no hay
  /// diferencia.
  String? get transactionType => switch (kind) {
    BalanceAdjustmentKind.income => 'income',
    BalanceAdjustmentKind.expense => 'expense',
    BalanceAdjustmentKind.none => null,
  };
}

/// Descripción del movimiento: "Ajuste de saldo" o
/// "Ajuste de saldo · (motivo)" si el usuario escribió un motivo.
String balanceAdjustmentDescription(String? note) {
  final trimmed = note?.trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
  if (trimmed.isEmpty) return kBalanceAdjustmentDescription;
  return '$kBalanceAdjustmentDescription · $trimmed';
}

/// ¿Es un movimiento de ajuste de saldo? (por categoría).
bool isBalanceAdjustmentCategory(String? category) =>
    category?.trim().toLowerCase() == kBalanceAdjustmentCategory.toLowerCase();

final NumberFormat _cop = NumberFormat.currency(
  symbol: r'$',
  decimalDigits: 0,
  locale: 'es_CO',
);

final NumberFormat _copCents = NumberFormat.currency(
  symbol: r'$',
  decimalDigits: 2,
  locale: 'es_CO',
);

/// Formato de moneda de la app (pesos enteros), mostrando centavos solo si el
/// valor los tiene, para no ocultar una diferencia real.
String formatAdjustmentMoney(num value) {
  final cents = toCents(value);
  if (cents % 100 == 0) return _cop.format(value);
  return _copCents.format(value);
}

/// Formatea el campo "Saldo real" mientras se escribe: puntos de miles como el
/// resto de la app, admitiendo un signo '-' inicial (una cuenta puede estar en
/// negativo, como Pibank en -935.438).
String formatSignedCopInput(String raw) {
  final negative = raw.trimLeft().startsWith('-');
  final body = formatCopInput(raw.replaceAll('-', ''));
  if (!negative) return body;
  return '-$body';
}

/// Lee el campo "Saldo real". Devuelve null si está vacío o es solo '-'.
double? parseSignedCopInput(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text == '-') return null;
  final negative = text.startsWith('-');
  final value = parseCopInput(text.replaceAll('-', ''));
  if (value == null) return null;
  final abs = value.abs();
  return negative ? -abs : abs;
}

/// [CopAmountFormatter] que además conserva un '-' inicial.
class SignedCopAmountFormatter extends TextInputFormatter {
  const SignedCopAmountFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = formatSignedCopInput(newValue.text);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
