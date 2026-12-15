import 'package:finanzapp_v2/features/investment_tools/data/dividend_comparator_storage.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_calculator.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Estado y acciones del Comparador de dividendos. Cada cambio se guarda en el
/// dispositivo.
class DividendComparatorNotifier
    extends AsyncNotifier<DividendComparatorState> {
  DividendComparatorStorage get _storage =>
      ref.read(dividendComparatorStorageProvider);

  @override
  Future<DividendComparatorState> build() => _storage.load();

  DividendComparatorState get _current =>
      state.valueOrNull ?? const DividendComparatorState();

  Future<void> _update(DividendComparatorState next) async {
    state = AsyncValue.data(next);
    await _storage.save(next);
  }

  Future<void> setAmountToInvest(double amount) =>
      _update(_current.copyWith(amountToInvest: amount < 0 ? 0 : amount));

  Future<void> setUsdRate(double rate) =>
      _update(_current.copyWith(usdRate: rate < 0 ? 0 : rate));

  Future<void> setSort(DividendSort sort) =>
      _update(_current.copyWith(sort: sort));

  /// Agrega la opción o la reemplaza si ya existe una con el mismo id.
  Future<void> upsertOption(DividendOption option) {
    final options = [..._current.options];
    final index = options.indexWhere((o) => o.id == option.id);
    if (index >= 0) {
      options[index] = option;
    } else {
      options.add(option);
    }
    return _update(_current.copyWith(options: options));
  }

  Future<void> removeOption(String id) => _update(
    _current.copyWith(
      options: _current.options.where((o) => o.id != id).toList(),
    ),
  );

  /// Carga un ejemplo ilustrativo (GEB y NVIDIA) para ver cómo funciona.
  Future<void> loadExample() => _update(dividendComparatorExample());
}

/// Ejemplo ilustrativo que el usuario carga a mano desde el estado vacío.
/// Los precios son de referencia (dic. 2026) y deben actualizarse.
DividendComparatorState dividendComparatorExample() {
  final now = DateTime.now().microsecondsSinceEpoch;
  return DividendComparatorState(
    amountToInvest: 4000000,
    usdRate: 4000,
    options: [
      DividendOption(
        id: 'ejemplo-geb-$now',
        name: 'GEB',
        price: 3000,
        priceCurrency: DividendCurrency.cop,
        dividendPerPayment: 100,
        dividendCurrency: DividendCurrency.cop,
        frequency: DividendFrequency.anual,
      ),
      DividendOption(
        id: 'ejemplo-nvdaco-$now',
        name: 'NVDACO',
        price: 421360,
        priceCurrency: DividendCurrency.cop,
        dividendPerPayment: 0.25,
        dividendCurrency: DividendCurrency.usd,
        frequency: DividendFrequency.trimestral,
      ),
    ],
  );
}

final dividendComparatorProvider =
    AsyncNotifierProvider<DividendComparatorNotifier, DividendComparatorState>(
      DividendComparatorNotifier.new,
    );

/// Resultados calculados y ordenados según el estado actual.
final dividendResultsProvider = Provider<List<DividendResult>>((ref) {
  final data = ref.watch(dividendComparatorProvider).valueOrNull;
  if (data == null) return const [];
  return const DividendCalculator().compare(
    options: data.options,
    amountToInvest: data.amountToInvest,
    usdRate: data.usdRate,
    sort: data.sort,
  );
});
