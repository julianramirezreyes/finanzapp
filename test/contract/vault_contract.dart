import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [VaultRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class VaultContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend lists [items] for the account.
  Future<VaultRepository> withItems(List<VaultItem> items);

  /// A repository whose backend accepts every write (create, update, delete,
  /// archive).
  Future<VaultRepository> accepting();

  /// A repository whose backend refuses to delete a card because it has
  /// movements.
  Future<VaultRepository> cardWithMovements();

  /// A repository whose backend settles [amount] of card debt.
  Future<VaultRepository> settling(double amount);

  /// A repository whose backend finds nothing left to settle (second settle).
  Future<VaultRepository> alreadySettled();

  /// A repository whose backend reports [summary] as the debt per card.
  Future<VaultRepository> withDebt(List<Map<String, dynamic>> summary);

  /// A repository whose backend rejects every call with a server error.
  Future<VaultRepository> failing();
}

VaultItem vaultItemFixture(
  String id, {
  String data = '{"card_type":"credit","cutoff_days":[15]}',
  bool isCard = true,
}) => VaultItem(
  id: id,
  accountId: 'acc-1',
  title: 'Item $id',
  data: data,
  isCard: isCard,
  createdAt: DateTime.utc(2026, 3, 1, 10),
);

/// The wire shape both backends answer with (Go JSON / the cast select).
Map<String, dynamic> vaultItemWireJson(VaultItem item) => {
  'id': item.id,
  'account_id': item.accountId,
  'title': item.title,
  'data': item.data,
  'is_card': item.isCard,
  'created_at': '2026-03-01T10:00:00+00:00',
};

/// Behavior every [VaultRepository] implementation must satisfy.
void runVaultContract(VaultContractDriver driver) {
  group('${driver.name} satisfies the VaultRepository contract', () {
    test(
      'getVaultItems returns the stored items with data as a string',
      () async {
        final repo = await driver.withItems([
          vaultItemFixture('i-1'),
          vaultItemFixture('i-2', data: '{"username":"julian"}', isCard: false),
        ]);

        final items = await repo.getVaultItems('acc-1');

        expect(items.map((i) => i.id), ['i-1', 'i-2']);
        expect(items.first.data, isA<String>());
        expect(items.first.isCard, isTrue);
        expect(items.first.cardType, 'credit');
        expect(items.first.cutoffDays, [15]);
        expect(items.last.isCard, isFalse);
        expect(items.last.parsedData['username'], 'julian');
        expect(items.first.createdAt, DateTime.utc(2026, 3, 1, 10));
      },
    );

    test('getVaultItems returns an empty list for an empty vault', () async {
      final repo = await driver.withItems(const []);

      expect(await repo.getVaultItems('acc-1'), isEmpty);
    });

    test('create, update and archive complete', () async {
      final repo = await driver.accepting();

      await repo.createVaultItem('acc-1', 'Visa', '{"a":1}', true);
      await repo.updateVaultItem('acc-1', 'i-1', 'Visa 2', '{"a":2}', true);
      await repo.archiveCard('acc-1', 'i-1');
    });

    test('deleting a card without movements completes', () async {
      final repo = await driver.accepting();

      await repo.deleteVaultItem('acc-1', 'i-1');
    });

    test('deleting a card with movements throws HasMovementsFailure', () async {
      final repo = await driver.cardWithMovements();

      await expectLater(
        repo.deleteVaultItem('acc-1', 'i-1'),
        throwsA(isA<HasMovementsFailure>()),
      );
    });

    test('settleCardDebt returns the settled amount', () async {
      final repo = await driver.settling(283530.5);

      expect(await repo.settleCardDebt('acc-1', 'i-1'), 283530.5);
    });

    test('settling again is idempotent and returns zero', () async {
      final repo = await driver.alreadySettled();

      expect(await repo.settleCardDebt('acc-1', 'i-1'), 0.0);
    });

    test('getVaultDebtSummary returns the debt per card', () async {
      final repo = await driver.withDebt([
        {
          'vault_card_id': 'i-1',
          'card_title': 'Visa',
          'total_debt': 300000,
          'month_debt': 120000.5,
          'cutoff_days': [15],
          'days_until_cutoff': 4,
          'installments': 1,
        },
      ]);

      final summary = await repo.getVaultDebtSummary('acc-1');

      expect(summary, hasLength(1));
      expect(summary.single['vault_card_id'], 'i-1');
      expect(summary.single['total_debt'], 300000);
      expect(summary.single['month_debt'], 120000.5);
    });

    test('getVaultDebtSummary returns an empty list without cards', () async {
      final repo = await driver.withDebt(const []);

      expect(await repo.getVaultDebtSummary('acc-1'), isEmpty);
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getVaultItems('acc-1'), throwsException);
      expect(repo.createVaultItem('acc-1', 'x', '{}', false), throwsException);
      expect(
        repo.updateVaultItem('acc-1', 'i-1', 'x', '{}', false),
        throwsException,
      );
      expect(repo.deleteVaultItem('acc-1', 'i-1'), throwsException);
      expect(repo.settleCardDebt('acc-1', 'i-1'), throwsException);
      expect(repo.archiveCard('acc-1', 'i-1'), throwsException);
      expect(repo.getVaultDebtSummary('acc-1'), throwsException);
    });
  }, skip: driver.skipReason);
}
