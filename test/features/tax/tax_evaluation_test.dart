import 'package:finanzapp_v2/features/tax/domain/tax_aggregates.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_evaluation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The `fz_tax_aggregates` snapshot as PostgREST delivers it. Thresholds are
/// JSON numbers that may arrive as `47065.00` (a seeded numeric column) or as
/// the integer `49799` (the SQL fallback), so tests feed both shapes.
Map<String, dynamic> snapshot({
  int year = 2026,
  Object grossIncome = 0,
  Object grossAssets = 0,
  Object ccConsumption = 0,
  Object totalPurchases = 0,
  Object movements = 0,
  Object uvt = 49799,
  Object grossIncomeUvt = 1400,
  Object grossAssetsUvt = 4500,
  Object ccConsumptionUvt = 1400,
  Object totalPurchasesUvt = 1400,
  Object totalTransfersUvt = 1400,
  Object? customUvt,
}) => {
  'year': year,
  'gross_income': grossIncome,
  'gross_assets': grossAssets,
  'cc_consumption': ccConsumption,
  'total_purchases': totalPurchases,
  'total_consignments': 1022,
  'movements': movements,
  'thresholds': {
    'uvt_value': uvt,
    'gross_income_uvt': grossIncomeUvt,
    'gross_assets_uvt': grossAssetsUvt,
    'cc_consumption_uvt': ccConsumptionUvt,
    'total_purchases_uvt': totalPurchasesUvt,
    'total_transfers_uvt': totalTransfersUvt,
  },
  'custom_uvt_value': customUvt,
};

void main() {
  group('evaluateTaxStatus', () {
    test('builds the five categories in the Go order with the Go names', () {
      final status = evaluateTaxStatus(TaxAggregates.fromJson(snapshot()));

      expect(status.categories.map((c) => c.category), [
        'Tope de Ingresos Brutos',
        'Tope de Patrimonio Bruto',
        'Tope de Compras y Consumos Totales',
        'Tope de Consumos mediante Tarjeta de Crédito',
        'Movimientos (Consignaciones, Depósitos o Inversiones)',
      ]);
    });

    test('maps each figure to its own category and threshold in UVT', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(
          snapshot(
            grossIncome: 10,
            grossAssets: 20,
            totalPurchases: 30,
            ccConsumption: 40,
            movements: 50,
            grossIncomeUvt: 1,
            grossAssetsUvt: 2,
            totalPurchasesUvt: 3,
            ccConsumptionUvt: 4,
            totalTransfersUvt: 5,
          ),
        ),
      );

      expect(status.categories.map((c) => c.currentValue), [
        10,
        20,
        30,
        40,
        50,
      ]);
      expect(status.categories.map((c) => c.thresholdUvt), [1, 2, 3, 4, 5]);
    });

    test('limit is threshold UVT times the default UVT and the DTO year', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(year: 2025, uvt: 49799)),
      );

      expect(status.year, 2025);
      expect(status.uvtValue, 49799);
      expect(status.categories[0].thresholdValue, 1400 * 49799);
      expect(status.categories[1].thresholdValue, 4500 * 49799);
    });

    test('percentage is value over limit and is_exceeded is false below', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(
          snapshot(
            grossIncome: 34859300, // half of 1400 * 49799 = 69718600
          ),
        ),
      );

      final income = status.categories.first;
      expect(income.thresholdValue, 69718600);
      expect(income.percentage, closeTo(0.5, 1e-12));
      expect(income.isExceeded, isFalse);
      expect(status.shouldDeclare, isFalse);
    });

    test('value equal to the limit is exceeded (>=) and declares', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(grossIncome: 69718600)),
      );

      expect(status.categories.first.isExceeded, isTrue);
      expect(status.categories.first.percentage, 1);
      expect(status.shouldDeclare, isTrue);
    });

    test('one cent below the limit is not exceeded', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(grossIncome: 69718599.99)),
      );

      expect(status.categories.first.isExceeded, isFalse);
      expect(status.shouldDeclare, isFalse);
    });

    test('a single exceeded category is enough to declare', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(movements: 69718600 * 2)),
      );

      expect(status.categories.last.isExceeded, isTrue);
      expect(status.categories.last.percentage, 2);
      expect(status.categories.take(4).every((c) => !c.isExceeded), isTrue);
      expect(status.shouldDeclare, isTrue);
    });

    test('zero limit never divides: percentage 0 and value 0 is exceeded', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(grossIncomeUvt: 0, grossIncome: 100)),
      );

      final income = status.categories.first;
      expect(income.thresholdValue, 0);
      expect(income.percentage, 0);
      expect(income.percentage.isFinite, isTrue);
      expect(income.isExceeded, isTrue);
      expect(status.shouldDeclare, isTrue);
    });

    test('a zero default UVT yields zero limits without NaN', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(uvt: 0)),
      );

      for (final c in status.categories) {
        expect(c.thresholdValue, 0);
        expect(c.percentage, 0);
        expect(c.isExceeded, isTrue);
      }
    });

    test('reads thresholds as num: 47065.00 and 49799 and doubles', () {
      final seeded = evaluateTaxStatus(
        TaxAggregates.fromJson(
          snapshot(
            year: 2024,
            uvt: 47065.00,
            grossIncomeUvt: 1400.00,
            grossAssetsUvt: 4500.0,
          ),
        ),
      );
      final fallback = evaluateTaxStatus(
        TaxAggregates.fromJson(snapshot(year: 2030, uvt: 49799)),
      );

      expect(seeded.uvtValue, 47065);
      expect(seeded.categories.first.thresholdValue, 1400 * 47065);
      expect(seeded.categories[1].thresholdUvt, 4500);
      expect(fallback.uvtValue, 49799);
      expect(fallback.categories.first.thresholdValue, 1400 * 49799);
    });

    test('reads money figures as num whether int or double', () {
      final status = evaluateTaxStatus(
        TaxAggregates.fromJson(
          snapshot(grossIncome: 1022, grossAssets: 805000.5, movements: 2667),
        ),
      );

      expect(status.categories[0].currentValue, 1022);
      expect(status.categories[1].currentValue, 805000.5);
      expect(status.categories[4].currentValue, 2667);
    });

    group('custom UVT', () {
      test('overrides the default and recomputes every category', () {
        final status = evaluateTaxStatus(
          TaxAggregates.fromJson(
            snapshot(grossIncome: 70000000, customUvt: 40000),
          ),
        );

        expect(status.uvtValue, 40000);
        final income = status.categories.first;
        expect(income.thresholdValue, 1400 * 40000);
        expect(income.thresholdUvt, 1400);
        expect(income.percentage, closeTo(70000000 / 56000000, 1e-12));
        expect(income.isExceeded, isTrue);
        expect(status.categories[1].thresholdValue, 4500 * 40000);
      });

      test('a higher custom UVT clears a category the default exceeded', () {
        final status = evaluateTaxStatus(
          TaxAggregates.fromJson(
            snapshot(grossIncome: 70000000, customUvt: 60000),
          ),
        );

        expect(status.categories.first.isExceeded, isFalse);
        expect(status.categories.first.thresholdValue, 1400 * 60000);
      });

      test('should_declare follows the final categories (option b): a lower '
          'custom UVT turns it on', () {
        final status = evaluateTaxStatus(
          TaxAggregates.fromJson(
            snapshot(grossIncome: 60000000, customUvt: 40000),
          ),
        );

        // Default UVT: 60M < 69.7M (not exceeded). Custom: 60M >= 56M.
        expect(status.categories.first.isExceeded, isTrue);
        expect(status.shouldDeclare, isTrue);
      });

      test('should_declare follows the final categories (option b): a higher '
          'custom UVT turns it off', () {
        final status = evaluateTaxStatus(
          TaxAggregates.fromJson(
            snapshot(grossIncome: 70000000, customUvt: 60000),
          ),
        );

        // Default UVT would exceed (70M >= 69.7M); custom 84M does not.
        expect(status.categories.every((c) => !c.isExceeded), isTrue);
        expect(status.shouldDeclare, isFalse);
      });

      test('null, zero and negative custom values are ignored', () {
        for (final custom in <Object?>[null, 0, 0.0, -5]) {
          final status = evaluateTaxStatus(
            TaxAggregates.fromJson(snapshot(customUvt: custom)),
          );
          expect(status.uvtValue, 49799, reason: 'custom=$custom');
          expect(status.categories.first.thresholdValue, 1400 * 49799);
        }
      });

      test('reads the custom UVT as num (decimal and integer)', () {
        final dec = evaluateTaxStatus(
          TaxAggregates.fromJson(snapshot(customUvt: 40000.5)),
        );
        final intg = evaluateTaxStatus(
          TaxAggregates.fromJson(snapshot(customUvt: 40000)),
        );

        expect(dec.uvtValue, 40000.5);
        expect(intg.uvtValue, 40000);
      });

      test('zero limit stays safe with a custom UVT', () {
        final status = evaluateTaxStatus(
          TaxAggregates.fromJson(
            snapshot(grossIncomeUvt: 0, grossIncome: 5, customUvt: 40000),
          ),
        );

        expect(status.categories.first.thresholdValue, 0);
        expect(status.categories.first.percentage, 0);
        expect(status.categories.first.isExceeded, isTrue);
      });
    });
  });
}
