import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/bank_movements/data/supabase_bank_movements_repository.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movements_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final bankMovementsRepositoryProvider = Provider<BankMovementsRepository>((
  ref,
) {
  return SupabaseBankMovementsRepository(ref.watch(supabaseClientProvider));
});

/// Everything the history screens need about one bank.
class BankMovementsData {
  const BankMovementsData({
    required this.movements,
    required this.context,
    required this.cards,
  });

  final List<BankMovement> movements;
  final BankContext context;

  /// Cards of this bank (archived included).
  final List<BankCardRef> cards;
}

/// All movements of the bank [bankId], newest first, interpreted from the
/// bank's point of view. Invalidated by [DataMutation.txEffects].
final bankMovementsProvider = FutureProvider.autoDispose
    .family<BankMovementsData, String>((ref, bankId) async {
      final repo = ref.watch(bankMovementsRepositoryProvider);

      final accountsFuture = ref.watch(accountsListProvider.future);
      final pocketsFuture = ref.watch(pocketsProvider(bankId).future);
      final bankCardsFuture = repo.getBankCards(bankId);
      final allCardsFuture = repo.getAllCards();
      final bankTxFuture = repo.getBankTransactions(bankId);

      final bankCards = await bankCardsFuture;
      final cardTx = await repo.getCardTransactions([
        for (final c in bankCards) c.id,
      ]);
      final accounts = await accountsFuture;
      final pockets = await pocketsFuture;
      final allCards = await allCardsFuture;
      final bankTx = await bankTxFuture;

      final ctx = BankContext(
        bankId: bankId,
        accountNames: {for (final a in accounts) a.id: a.name},
        pocketNames: {for (final p in pockets) p.id: p.name},
        cardNames: {for (final c in bankCards) c.id: c.title},
        cardOwnerById: {for (final c in allCards) c.id: c.accountId},
        bankIsInvestment: accounts.any(
          (a) => a.id == bankId && a.type.toLowerCase() == 'investment',
        ),
      );

      return BankMovementsData(
        movements: buildBankMovements([...bankTx, ...cardTx], ctx),
        context: ctx,
        cards: bankCards,
      );
    });
