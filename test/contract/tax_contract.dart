import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the backend knows for a year, in domain terms. Each driver turns it
/// into its own transport stubs: the Go DTO for Http, the
/// `fz_tax_aggregates` snapshot for Supabase.
class TaxScenario {
  const TaxScenario({
    this.year = 2026,
    this.grossIncome = 0,
    this.grossAssets = 0,
    this.ccConsumption = 0,
    this.totalPurchases = 0,
    this.movements = 0,
    this.uvt = 49799,
    this.grossIncomeUvt = 1400,
    this.grossAssetsUvt = 4500,
    this.ccConsumptionUvt = 1400,
    this.totalPurchasesUvt = 1400,
    this.totalTransfersUvt = 1400,
    this.customUvt,
  });

  final int year;
  final double grossIncome;
  final double grossAssets;
  final double ccConsumption;
  final double totalPurchases;
  final double movements;
  final double uvt;
  final double grossIncomeUvt;
  final double grossAssetsUvt;
  final double ccConsumptionUvt;
  final double totalPurchasesUvt;
  final double totalTransfersUvt;
  final double? customUvt;
}

/// Builds a [TaxRepository] wired to a controllable backend double.
abstract class TaxContractDriver {
  String get name;

  String? get skipReason => null;

  /// Non-null when this implementation intentionally differs from Go for a
  /// custom UVT's effect on `should_declare` (decision 2026-10-13, option b):
  /// the Go API computed it with the default UVT and never refreshed it.
  String? get shouldDeclareWithCustomUvtSkip => null;

  /// A repository whose backend answers [scenario] for its year.
  Future<TaxRepository> withScenario(TaxScenario scenario);

  /// A repository whose backend accepts a UVT update.
  Future<TaxRepository> accepting();

  /// A repository whose backend rejects every call with a server error.
  Future<TaxRepository> failing();
}

/// Behavior every [TaxRepository] implementation must satisfy.
void runTaxContract(TaxContractDriver driver) {
  group('${driver.name} satisfies the TaxRepository contract', () {
    test(
      'returns the five categories in order with the screen names',
      () async {
        final repo = await driver.withScenario(const TaxScenario());

        final status = await repo.getTaxStatus(2026);

        expect(status.year, 2026);
        expect(status.uvtValue, 49799);
        expect(status.categories.map((c) => c.category), [
          'Tope de Ingresos Brutos',
          'Tope de Patrimonio Bruto',
          'Tope de Compras y Consumos Totales',
          'Tope de Consumos mediante Tarjeta de Crédito',
          'Movimientos (Consignaciones, Depósitos o Inversiones)',
        ]);
        expect(status.shouldDeclare, isFalse);
      },
    );

    test('maps figures, UVT multipliers, limits and percentages', () async {
      final repo = await driver.withScenario(
        const TaxScenario(
          grossIncome: 10000000,
          grossAssets: 20000000,
          totalPurchases: 30000000,
          ccConsumption: 40000000,
          movements: 50000000,
          grossIncomeUvt: 1,
          grossAssetsUvt: 2,
          totalPurchasesUvt: 3,
          ccConsumptionUvt: 4,
          totalTransfersUvt: 5,
        ),
      );

      final c = (await repo.getTaxStatus(2026)).categories;

      expect(c.map((x) => x.currentValue), [
        10000000,
        20000000,
        30000000,
        40000000,
        50000000,
      ]);
      expect(c.map((x) => x.thresholdUvt), [1, 2, 3, 4, 5]);
      expect(c[0].thresholdValue, 49799);
      expect(c[4].thresholdValue, 5 * 49799);
      expect(c[0].percentage, closeTo(10000000 / 49799, 1e-9));
      expect(c[0].isExceeded, isTrue);
    });

    test('a value equal to the limit is exceeded and declares', () async {
      final repo = await driver.withScenario(
        const TaxScenario(grossIncome: 69718600),
      );

      final status = await repo.getTaxStatus(2026);

      expect(status.categories.first.isExceeded, isTrue);
      expect(status.categories.first.percentage, 1);
      expect(status.shouldDeclare, isTrue);
    });

    test(
      'below the limit nothing is exceeded and it does not declare',
      () async {
        final repo = await driver.withScenario(
          const TaxScenario(grossIncome: 34859300),
        );

        final status = await repo.getTaxStatus(2026);

        expect(status.categories.first.percentage, closeTo(0.5, 1e-12));
        expect(status.categories.every((c) => !c.isExceeded), isTrue);
        expect(status.shouldDeclare, isFalse);
      },
    );

    test(
      'a zero limit has percentage 0 (no division) and is exceeded',
      () async {
        final repo = await driver.withScenario(
          const TaxScenario(grossIncomeUvt: 0, grossIncome: 100),
        );

        final income = (await repo.getTaxStatus(2026)).categories.first;

        expect(income.thresholdValue, 0);
        expect(income.percentage, 0);
        expect(income.isExceeded, isTrue);
      },
    );

    test('a seeded year keeps its own UVT (47065) and multipliers', () async {
      final repo = await driver.withScenario(
        const TaxScenario(year: 2024, uvt: 47065, grossAssetsUvt: 4500),
      );

      final status = await repo.getTaxStatus(2024);

      expect(status.year, 2024);
      expect(status.uvtValue, 47065);
      expect(status.categories[1].thresholdValue, 4500 * 47065);
    });

    test('a custom UVT overrides the default for every category', () async {
      final repo = await driver.withScenario(
        const TaxScenario(grossIncome: 70000000, customUvt: 40000),
      );

      final status = await repo.getTaxStatus(2026);

      expect(status.uvtValue, 40000);
      expect(status.categories.first.thresholdValue, 1400 * 40000);
      expect(status.categories[1].thresholdValue, 4500 * 40000);
      expect(
        status.categories.first.percentage,
        closeTo(70000000 / 56000000, 1e-12),
      );
      expect(status.categories.first.isExceeded, isTrue);
    });

    test(
      'a higher custom UVT clears the category flag (is_exceeded)',
      () async {
        final repo = await driver.withScenario(
          const TaxScenario(grossIncome: 70000000, customUvt: 60000),
        );

        final status = await repo.getTaxStatus(2026);

        expect(status.categories.first.isExceeded, isFalse);
      },
    );

    test(
      'should_declare follows the final categories after a custom UVT',
      () async {
        final repo = await driver.withScenario(
          const TaxScenario(grossIncome: 70000000, customUvt: 60000),
        );

        final status = await repo.getTaxStatus(2026);

        // Default UVT would exceed (70M >= 69.7M); custom limit is 84M.
        expect(status.shouldDeclare, isFalse);
      },
      skip: driver.shouldDeclareWithCustomUvtSkip,
    );

    test('updateUvtValue completes', () async {
      final repo = await driver.accepting();

      await repo.updateUvtValue(2026, 52000);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getTaxStatus(2026), throwsException);
      expect(repo.updateUvtValue(2026, 52000), throwsException);
    });
  }, skip: driver.skipReason);
}
