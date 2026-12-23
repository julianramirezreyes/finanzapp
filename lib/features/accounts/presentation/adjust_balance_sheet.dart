import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/features/accounts/domain/balance_adjustment.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Abre la hoja "Ajustar saldo" de la cuenta [accountId].
///
/// [currentBalance] es el saldo que muestra el header de la cuenta (el saldo
/// disponible de la cuenta; los bolsillos se manejan aparte y no se tocan).
/// Devuelve el ajuste aplicado, o null si se canceló.
Future<BalanceAdjustment?> showAdjustBalanceSheet(
  BuildContext context, {
  required String accountId,
  required String accountName,
  required double currentBalance,
  double pocketsTotal = 0,
  bool isInvestment = false,
}) {
  return showModalBottomSheet<BalanceAdjustment>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppSpacing.cardRadius * 1.5),
      ),
    ),
    builder: (_) => AdjustBalanceSheet(
      accountId: accountId,
      accountName: accountName,
      currentBalance: currentBalance,
      pocketsTotal: pocketsTotal,
      isInvestment: isInvestment,
    ),
  );
}

class AdjustBalanceSheet extends ConsumerStatefulWidget {
  const AdjustBalanceSheet({
    super.key,
    required this.accountId,
    required this.accountName,
    required this.currentBalance,
    this.pocketsTotal = 0,
    this.isInvestment = false,
  });

  final String accountId;
  final String accountName;
  final double currentBalance;
  final double pocketsTotal;

  /// Cuenta de inversión: la nota habla de "inversiones" en vez de
  /// "bolsillos".
  final bool isInvestment;

  @override
  ConsumerState<AdjustBalanceSheet> createState() => _AdjustBalanceSheetState();
}

class _AdjustBalanceSheetState extends ConsumerState<AdjustBalanceSheet> {
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  BalanceAdjustment? get _adjustment {
    final target = parseSignedCopInput(_amountController.text);
    if (target == null) return null;
    return BalanceAdjustment.of(
      currentBalance: widget.currentBalance,
      targetBalance: target,
    );
  }

  Future<void> _submit() async {
    final adjustment = _adjustment;
    final type = adjustment?.transactionType;
    if (adjustment == null || type == null || _saving) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(transactionRepositoryProvider)
          .createTransaction(
            accountId: widget.accountId,
            amount: adjustment.amount,
            type: type,
            category: kBalanceAdjustmentCategory,
            description: balanceAdjustmentDescription(_noteController.text),
            date: DateTime.now(),
            context: 'personal',
          );
      if (!mounted) return;
      // Mismo conjunto de efectos que cualquier movimiento de dinero:
      // dashboard, cuentas (saldo del header), transacciones, historial,
      // presupuestos, hogar y movimientos del banco.
      invalidateAfterMutation(ref, scope: {DataMutation.txEffects});
      Navigator.of(context).pop(adjustment);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is DataFailure
            ? e.message
            : 'No se pudo ajustar el saldo. Intenta de nuevo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final adjustment = _adjustment;
    final canSubmit = adjustment != null && !adjustment.isNoop && !_saving;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: scrollPaddingWithBottomInset(
          context,
          const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            0,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: context.stateFill(AppColors.primary),
                    borderRadius: BorderRadius.circular(
                      AppSpacing.buttonRadius,
                    ),
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ajustar saldo',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.accountName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: context.stateFill(AppColors.info),
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Saldo registrado'),
                  Text(
                    formatAdjustmentMoney(widget.currentBalance),
                    key: const Key('adjust-balance-current'),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                      color: widget.currentBalance < 0
                          ? AppColors.expense
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.pocketsTotal != 0) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Este saldo no incluye tus '
                '${widget.isInvestment ? 'inversiones' : 'bolsillos'} '
                '(${formatAdjustmentMoney(widget.pocketsTotal)}). '
                'El ajuste solo cambia el saldo de la cuenta.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            TextField(
              key: const Key('adjust-balance-target'),
              controller: _amountController,
              autofocus: true,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              inputFormatters: const [SignedCopAmountFormatter()],
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                labelText: 'Saldo actual real',
                hintText: 'Ej. 0',
                prefixText: r'$ ',
                helperText: 'Escribe cuánto tienes hoy en esta cuenta',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('adjust-balance-toggle-sign'),
                onPressed: _saving ? null : _toggleSign,
                icon: const Icon(Icons.exposure_rounded, size: 18),
                label: const Text('Cambiar signo (+/−)'),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _PreviewCard(adjustment: adjustment),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              key: const Key('adjust-balance-note'),
              controller: _noteController,
              enabled: !_saving,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Motivo (opcional)',
                hintText: 'Ej. Rendimientos',
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _error!,
                key: const Key('adjust-balance-error'),
                style: const TextStyle(color: AppColors.expense),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    key: const Key('adjust-balance-confirm'),
                    onPressed: canSubmit ? _submit : null,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded),
                    label: const Text('Ajustar saldo'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _toggleSign() {
    final text = _amountController.text;
    final next = text.startsWith('-') ? text.substring(1) : '-$text';
    _amountController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() {});
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.adjustment});

  final BalanceAdjustment? adjustment;

  @override
  Widget build(BuildContext context) {
    final a = adjustment;
    final Color color;
    final IconData icon;
    final String text;
    if (a == null) {
      color = AppColors.textSecondary;
      icon = Icons.info_outline_rounded;
      text = 'Escribe tu saldo actual para ver el ajuste';
    } else {
      switch (a.kind) {
        case BalanceAdjustmentKind.income:
          color = AppColors.income;
          icon = Icons.arrow_downward_rounded;
          text =
              'Se registrará un ingreso de '
              '+${formatAdjustmentMoney(a.amount)}';
        case BalanceAdjustmentKind.expense:
          color = AppColors.expense;
          icon = Icons.arrow_upward_rounded;
          text =
              'Se registrará un gasto de '
              '-${formatAdjustmentMoney(a.amount)}';
        case BalanceAdjustmentKind.none:
          color = AppColors.textSecondary;
          icon = Icons.check_circle_outline_rounded;
          text = 'El saldo ya coincide';
      }
    }

    return Container(
      key: const Key('adjust-balance-preview'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.stateFill(color),
        borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: AppSpacing.iconSizeMedium),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
                if (a != null && !a.isNoop)
                  Text(
                    'Nuevo saldo: ${formatAdjustmentMoney(a.targetBalance)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
