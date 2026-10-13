import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/http_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/accounts/domain/vault_repository.dart';

final vaultRepositoryProvider = Provider<VaultRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.vault)) {
    DataSource.http => HttpVaultRepository(ref.watch(dioProvider)),
    DataSource.supabase => SupabaseVaultRepository(
      ref.watch(supabaseClientProvider),
    ),
  };
});

final vaultItemsProvider = FutureProvider.family<List<VaultItem>, String>((
  ref,
  accountId,
) async {
  return ref.watch(vaultRepositoryProvider).getVaultItems(accountId);
});

final creditCardsProvider = FutureProvider.family<List<VaultItem>, String>((
  ref,
  accountId,
) async {
  final items = await ref
      .watch(vaultRepositoryProvider)
      .getVaultItems(accountId);
  return items.where((item) {
    if (!item.isCard) return false;
    return item.cardType == 'credit';
  }).toList();
});

final allCreditCardsProvider = FutureProvider<List<VaultItem>>((ref) async {
  // Await the accounts future so this provider stays in `loading` until they
  // resolve and propagates a real error if they fail — instead of silently
  // emitting an empty list while accounts are still loading.
  final accounts = await ref.watch(accountsListProvider.future);
  final allCards = <VaultItem>[];
  for (final account in accounts) {
    try {
      final cards = await ref.watch(creditCardsProvider(account.id).future);
      allCards.addAll(cards);
    } catch (_) {
      // A single account whose vault fails to load must not empty the whole
      // list. Skip it and keep the cards from the accounts that did load.
      continue;
    }
  }
  return allCards;
});

final vaultDebtSummaryProvider =
    FutureProvider.family<List<Map<String, dynamic>>, String>((
      ref,
      accountId,
    ) async {
      return ref.watch(vaultRepositoryProvider).getVaultDebtSummary(accountId);
    });

// Credit cards with debt info for the dropdown
final creditCardsWithDebtProvider = FutureProvider<List<Map<String, dynamic>>>((
  ref,
) async {
  // Await the accounts future (don't collapse loading/error to []). Stays in
  // `loading` until accounts resolve and surfaces a real error if they fail.
  final accounts = await ref.watch(accountsListProvider.future);
  final vaultRepo = ref.watch(vaultRepositoryProvider);
  final allCardsWithDebt = <Map<String, dynamic>>[];
  for (final account in accounts) {
    try {
      // Get both vault items and debt summary
      final items = await vaultRepo.getVaultItems(account.id);
      final debts = await vaultRepo.getVaultDebtSummary(account.id);

      // Filter credit cards and match with debt
      final creditCards = items.where(
        (item) => item.isCard && item.cardType == 'credit',
      );
      for (final card in creditCards) {
        // Find matching debt (match by vault_card_id)
        final debtInfo = debts.firstWhere(
          (d) => d['vault_card_id'] == card.id,
          orElse: () => <String, dynamic>{'total_debt': 0.0, 'month_debt': 0.0},
        );
        allCardsWithDebt.add({
          'id': card.id,
          'account_id': account.id,
          'title': card.title,
          'total_debt': debtInfo['total_debt'] ?? 0.0,
          'month_debt': debtInfo['month_debt'] ?? 0.0,
        });
      }
    } catch (_) {
      // A single account whose vault/debt call fails (e.g. a transient 401)
      // must not empty the whole dropdown. Skip it and keep the rest.
      continue;
    }
  }
  return allCardsWithDebt;
});
