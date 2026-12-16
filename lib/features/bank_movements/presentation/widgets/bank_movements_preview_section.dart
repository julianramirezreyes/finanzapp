import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/widgets/bank_movement_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// "Movimientos" section of the bank (vault) screen: the latest movements of
/// the bank and a "Ver todo" entry to the full history.
class BankMovementsPreviewSection extends ConsumerWidget {
  const BankMovementsPreviewSection({
    super.key,
    required this.accountId,
    required this.accountName,
    this.previewCount = 5,
  });

  final String accountId;
  final String accountName;
  final int previewCount;

  void _openAll(BuildContext context) {
    context.push(
      '/accounts/$accountId/vault/movements',
      extra: {'name': accountName},
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(bankMovementsProvider(accountId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Movimientos',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.onSurface,
              ),
            ),
            TextButton.icon(
              onPressed: () => _openAll(context),
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
              iconAlignment: IconAlignment.end,
              label: const Text('Ver todo'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        async.when(
          loading: () => const _LoadingPlaceholder(),
          error: (e, _) => _Message(
            icon: Icons.error_outline,
            text: 'No se pudieron cargar los movimientos',
            actionLabel: 'Reintentar',
            onAction: () => ref.invalidate(bankMovementsProvider(accountId)),
          ),
          data: (data) {
            if (data.movements.isEmpty) {
              return const _Message(
                icon: Icons.receipt_long_outlined,
                text: 'Este banco aún no tiene movimientos',
              );
            }
            final preview = data.movements.take(previewCount).toList();
            return Column(
              children: [
                for (final m in preview)
                  BankMovementTile(movement: m, onTap: () => _openAll(context)),
                if (data.movements.length > previewCount)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => _openAll(context),
                        child: Text(
                          'Ver los ${data.movements.length} movimientos',
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: context.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      ),
      child: Row(
        children: [
          Icon(icon, color: AppColors.textMuted),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: AppColors.textMuted)),
          ),
          if (actionLabel != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}

class _LoadingPlaceholder extends StatelessWidget {
  const _LoadingPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 72,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      ),
      child: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}
