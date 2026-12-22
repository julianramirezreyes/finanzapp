import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/pay_credit_card_provider.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/pay_credit_card_use_case.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class AddTransactionScreen extends ConsumerStatefulWidget {
  final Transaction? transactionToEdit;

  const AddTransactionScreen({super.key, this.transactionToEdit});

  @override
  ConsumerState<AddTransactionScreen> createState() =>
      _AddTransactionScreenState();
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  final _formKey = GlobalKey<FormState>();

  String _type = 'expense';
  double _amount = 0;
  String _description = '';
  DateTime _date = DateTime.now();
  String _context = 'personal';
  String? _accountId;
  String? _destinationAccountId;
  String? _pocketId;
  bool _excludeFromBalance = false;
  bool _paidWithCreditCard = false;
  bool _payingCreditCard = false; // Nueva opción: pagar deuda de TC
  String? _creditCardAccountId; // Selected credit card ID

  /// Credit card used as the source of a transfer (cash advance).
  String? _advanceCardId;
  int _installments = 1;

  String? _selectionValue;

  bool get _isEditing => widget.transactionToEdit != null;

  /// Editing a card payment: its identity (type, card, category) is fixed by
  /// the server, so the type selector and the card are locked.
  bool get _isEditingCanonicalPayment =>
      _isEditing && _isCanonicalCardPayment(widget.transactionToEdit!);

  static const String _lockedOnEdit = 'No se puede cambiar al editar';

  @override
  void initState() {
    super.initState();
    if (widget.transactionToEdit != null) {
      final t = widget.transactionToEdit!;
      _type = t.type;
      _amount = t.amount;
      _description = t.description;
      _date = t.date;
      _context = t.context;
      _accountId = t.accountId;
      _destinationAccountId = t.destinationAccountId;
      _pocketId = t.pocketId;
      _excludeFromBalance = t.excludeFromBalance;
      _paidWithCreditCard = t.paidWithCreditCard;
      if (t.type == 'transfer' && t.vaultCardId != null) {
        _advanceCardId = t.vaultCardId;
      } else {
        _creditCardAccountId = t.vaultCardId;
      }
      _installments = t.installments ?? 1;
      _payingCreditCard = _isCanonicalCardPayment(t);

      if (_payingCreditCard) {
        _selectionValue = 'static:GastoGeneral';
      } else if (t.budgetId != null) {
        _selectionValue = "budget:${t.budgetId}";
      } else {
        _selectionValue = "static:${t.category}";
      }
    }
  }

  bool _isCanonicalCardPayment(Transaction transaction) =>
      transaction.type == 'expense' &&
      transaction.category == 'Pago Tarjeta' &&
      !transaction.paidWithCreditCard &&
      transaction.vaultCardId != null;

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(accountsListProvider);
    final isEditing = widget.transactionToEdit != null;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Editar Transacción' : 'Nueva Transacción'),
        backgroundColor: isDark
            ? AppColors.surfaceDark
            : AppColors.surfaceLight,
        elevation: 0,
      ),
      body: accountsAsync.when(
        data: (accounts) {
          final currency = NumberFormat.currency(
            symbol: '\$',
            decimalDigits: 0,
          );
          final cards =
              ref.watch(creditCardsWithDebtProvider).valueOrNull ??
              const <Map<String, dynamic>>[];

          if (accounts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xxl),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 64,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      'Por favor, crea una cuenta primero.',
                      style: TextStyle(
                        fontSize: 16,
                        color: AppColors.textSecondary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }

          if (_accountId == null && accounts.isNotEmpty) {
            _accountId = accounts.first.id;
          }

          return SingleChildScrollView(
            padding: scrollPaddingWithBottomInset(
              context,
              EdgeInsets.only(
                left: AppSpacing.lg,
                right: AppSpacing.lg,
                top: AppSpacing.lg,
                bottom:
                    MediaQuery.of(context).viewInsets.bottom + AppSpacing.xxxl,
              ),
            ),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTypeSelector(context),
                  const SizedBox(height: AppSpacing.xxl),
                  _buildAmountField(),
                  const SizedBox(height: AppSpacing.lg),
                  _buildDescriptionField(),
                  const SizedBox(height: AppSpacing.lg),
                  _buildDateAndContextRow(isDark),
                  const SizedBox(height: AppSpacing.lg),
                  _buildCategorySelector(ref),
                  const SizedBox(height: AppSpacing.lg),
                  _buildAccountSelector(
                    _payingCreditCard
                        ? payableSourceAccounts(accounts)
                        : accounts,
                    cards,
                    currency,
                  ),
                  if (_type == 'transfer') ...[
                    const SizedBox(height: AppSpacing.lg),
                    _buildDestinationAccountSelector(accounts, currency),
                  ],
                  if (_advanceCardId == null && !_payingCreditCard) ...[
                    const SizedBox(height: AppSpacing.lg),
                    _buildExcludeFromBalanceSwitch(isDark),
                  ],
                  if (_type == 'expense') ...[
                    const SizedBox(height: AppSpacing.sm),
                    _buildPayCreditCardDebtSwitch(isDark, accounts),
                    // Paying a card is its own movement: it cannot also be a
                    // card purchase.
                    if (!_payingCreditCard) ...[
                      const SizedBox(height: AppSpacing.sm),
                      _buildCreditCardSwitch(isDark),
                    ],
                  ],
                  const SizedBox(height: AppSpacing.xxxl),
                  _buildSubmitButton(isEditing, isDark),
                ],
              ),
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) => Center(child: Text('Error: $err')),
      ),
    );
  }

  Widget _buildTypeSelector(BuildContext context) {
    return SegmentedButton<String>(
      segments: [
        ButtonSegment(
          value: 'expense',
          label: const Text('Gasto'),
          icon: const Icon(Icons.arrow_downward, size: 18),
        ),
        ButtonSegment(
          value: 'income',
          label: const Text('Ingreso'),
          icon: const Icon(Icons.arrow_upward, size: 18),
        ),
        ButtonSegment(
          value: 'transfer',
          label: const Text('Transferencia'),
          icon: const Icon(Icons.swap_horiz, size: 18),
        ),
      ],
      selected: {_type},
      onSelectionChanged: _isEditingCanonicalPayment
          ? null
          : (Set<String> newSelection) {
              setState(() {
                _type = newSelection.first;
                // The payment toggle only exists for expenses.
                if (_type != 'expense') _payingCreditCard = false;
                if (_type == 'transfer') {
                  _selectionValue = null;
                } else {
                  _advanceCardId = null;
                  if (_destinationAccountId == _accountId) {
                    _destinationAccountId = null;
                  }
                }
              });
            },
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            if (_type == 'expense') {
              return context.stateFill(AppColors.expense);
            }
            if (_type == 'income') {
              return context.stateFill(AppColors.income);
            }
            return context.stateFill(AppColors.investment);
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.selected)) {
            if (_type == 'expense') return AppColors.expense;
            if (_type == 'income') return AppColors.income;
            return AppColors.investment;
          }
          return AppColors.textSecondary;
        }),
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildAmountField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Monto',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          initialValue: isEditingAmount() ? formatCopValue(_amount) : null,
          decoration: InputDecoration(
            prefixText: '\$ ',
            prefixStyle: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: _type == 'expense'
                  ? AppColors.expense
                  : _type == 'income'
                  ? AppColors.income
                  : AppColors.investment,
            ),
            hintText: '0',
            filled: true,
            fillColor: context.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.borderLight),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.primary, width: 2),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.expense),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
          ),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          keyboardType: TextInputType.number,
          inputFormatters: const [CopAmountFormatter()],
          textInputAction: TextInputAction.next,
          validator: (value) {
            final v = parseCopInput(value ?? '');
            if (v == null || v <= 0) return 'Monto inválido';
            return null;
          },
          onSaved: (value) => _amount = parseCopInput(value ?? '') ?? 0,
        ),
      ],
    );
  }

  bool isEditingAmount() {
    return widget.transactionToEdit != null && _amount > 0;
  }

  Widget _buildDescriptionField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Descripción',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          initialValue: _description,
          decoration: InputDecoration(
            hintText: _type == 'income'
                ? '¿De dónde viene el ingreso?'
                : _type == 'transfer'
                ? 'Concepto de la transferencia'
                : '¿Qué gastaste?',
            filled: true,
            fillColor: context.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.borderLight),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              borderSide: BorderSide(color: AppColors.primary, width: 2),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
          ),
          textCapitalization: TextCapitalization.sentences,
          onSaved: (value) => _description = value ?? '',
        ),
      ],
    );
  }

  Widget _buildDateAndContextRow(bool isDark) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fecha',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  decoration: BoxDecoration(
                    color: context.surface,
                    borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today,
                        size: 20,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          DateFormat.yMMMd('es_CO').format(_date),
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Contexto',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                decoration: BoxDecoration(
                  color: context.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: ValueKey(_context),
                    value: _context,
                    isExpanded: true,
                    isDense: true,
                    items: const [
                      DropdownMenuItem(
                        value: 'personal',
                        child: Row(
                          children: [
                            Icon(Icons.person_outline, size: 18),
                            SizedBox(width: 8),
                            Text('Personal'),
                          ],
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'household',
                        child: Row(
                          children: [
                            Icon(Icons.home_outlined, size: 18),
                            SizedBox(width: 8),
                            Text('Hogar'),
                          ],
                        ),
                      ),
                    ],
                    // Locked only where the server fixes it: edits keep the stored
                    // context and card payments are always personal. A card
                    // purchase (paid with credit card) may be personal OR
                    // household: the goal list is per context, so the selection
                    // resets, but the card toggle and card are kept.
                    onChanged: (_isEditing || _payingCreditCard)
                        ? null
                        : (v) {
                            setState(() {
                              _context = v!;
                              _selectionValue = null;
                            });
                          },
                  ),
                ),
              ),
              if (_isEditing || _payingCreditCard)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    _isEditing
                        ? _lockedOnEdit
                        : 'Los pagos de tarjeta son personales',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategorySelector(WidgetRef ref) {
    if (_payingCreditCard) {
      return _buildCanonicalPaymentCategory();
    }
    final householdAsync = ref.watch(householdProvider);
    final String? currentHouseholdId = householdAsync.valueOrNull?.id;
    final String? targetHouseholdId = _context == 'household'
        ? currentHouseholdId
        : null;
    final budgetsAsync = ref.watch(budgetsListProvider(targetHouseholdId));

    return budgetsAsync.when(
      data: (budgets) {
        final List<DropdownMenuItem<String>> items = [];

        if (_type == 'income') {
          items.addAll([
            const DropdownMenuItem(
              value: "static:Salario",
              child: Text("Salario"),
            ),
            const DropdownMenuItem(
              value: "static:Honorarios",
              child: Text("Honorarios"),
            ),
            const DropdownMenuItem(
              value: "static:Regalo",
              child: Text("Regalo"),
            ),
            const DropdownMenuItem(
              value: "static:Inversión",
              child: Text("Rendimiento Inversión"),
            ),
            const DropdownMenuItem(
              value: "static:Otros",
              child: Text("Otros Ingresos"),
            ),
          ]);
        } else {
          // Gasto General - not linked to any budget
          items.add(
            const DropdownMenuItem(
              value: "static:GastoGeneral",
              child: Text("Gasto General"),
            ),
          );

          if (budgets.isNotEmpty) {
            final currency = NumberFormat.currency(
              symbol: '\$',
              decimalDigits: 0,
            );

            for (var b in budgets) {
              // Mostrar progreso si hay monthlyQuota configurado (para personal y hogar)
              String subtitle = '';
              if (b.monthlyQuota > 0) {
                final double spent = b.currentAmount;
                final double limit = b.monthlyQuota;
                final double available = limit - spent;
                final int percentage = limit > 0
                    ? ((spent / limit) * 100).round()
                    : 0;
                subtitle =
                    '$percentage% - ${currency.format(available)} libres';
              } else {
                subtitle = b.isRecurrent ? 'Fijo' : 'Meta';
              }

              items.add(
                DropdownMenuItem(
                  value: "budget:${b.id}",
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(b.category, style: const TextStyle(fontSize: 14)),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 10,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
          }

          if (_type == 'transfer') {
            items.insert(
              0,
              const DropdownMenuItem(
                value: "static:Transferencia",
                child: Text("Transferencia General"),
              ),
            );
          }

          if (items.isEmpty) {
            items.addAll([
              const DropdownMenuItem(
                value: "static:General",
                child: Text("General"),
              ),
              const DropdownMenuItem(
                value: "static:Otros",
                child: Text("Otros Gastos"),
              ),
            ]);
          }
        }

        // Keep what is stored: a category that is not in today's list (for
        // example a "Pago Tarjeta" row that is not a canonical payment) must
        // not be silently replaced by the first item on save.
        final stored = widget.transactionToEdit;
        if (stored != null &&
            stored.budgetId == null &&
            _type == stored.type &&
            _selectionValue == 'static:${stored.category}' &&
            !items.any((i) => i.value == _selectionValue)) {
          items.add(
            DropdownMenuItem(
              value: _selectionValue,
              child: Text(stored.category),
            ),
          );
        }

        if (_selectionValue == null ||
            !items.any((i) => i.value == _selectionValue)) {
          if (items.isNotEmpty) _selectionValue = items.first.value;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Categoría',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              decoration: BoxDecoration(
                color: context.surface,
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: ValueKey("cat_$_context$_type"),
                  value: _selectionValue,
                  isExpanded: true,
                  isDense: true,
                  items: items,
                  onChanged: (v) => setState(() => _selectionValue = v),
                ),
              ),
            ),
          ],
        );
      },
      loading: () => const Center(child: LinearProgressIndicator()),
      error: (e, s) => Text("Error cargando categorías: $e"),
    );
  }

  Widget _buildCanonicalPaymentCategory() {
    return Semantics(
      container: true,
      label: 'Pago de tarjeta: las compras ya consumen sus metas',
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: context.stateFill(AppColors.warning),
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          border: Border.all(color: AppColors.warning),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Gasto General',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: AppColors.warning,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Esta selección no consume una meta.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Las compras con tarjeta ya consumen sus metas; asignar este pago duplicaría el gasto.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAccountSelector(
    List<dynamic> accounts,
    List<Map<String, dynamic>> cards,
    NumberFormat currency,
  ) {
    final sourceValue = _advanceCardId != null
        ? 'card:$_advanceCardId'
        : _accountId;
    final items = <DropdownMenuItem<String>>[
      for (final account in accounts)
        DropdownMenuItem<String>(
          value: account.id as String,
          child: Text('${account.name} (${currency.format(account.balance)})'),
        ),
      if (_type == 'transfer')
        for (final card in cards)
          DropdownMenuItem<String>(
            value: 'card:${card['id']}',
            child: Text('${card['title']} · Tarjeta'),
          ),
    ];
    if (_type == 'transfer' &&
        _advanceCardId != null &&
        !cards.any((card) => card['id'] == _advanceCardId)) {
      items.add(
        DropdownMenuItem<String>(
          value: 'card:$_advanceCardId',
          child: const Text('Tarjeta'),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cuenta',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _type == 'transfer' ? 'Banco o tarjeta de crédito' : 'Cuenta origen',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          decoration: BoxDecoration(
            color: context.surface,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: ValueKey(sourceValue),
              value: sourceValue,
              isExpanded: true,
              items: items,
              onChanged: (v) => setState(() {
                if (v != null && v.startsWith('card:')) {
                  final cardId = v.substring(5);
                  Map<String, dynamic>? card;
                  for (final item in cards) {
                    if (item['id'] == cardId) {
                      card = item;
                      break;
                    }
                  }
                  _advanceCardId = cardId;
                  _accountId = card?['account_id'] as String? ?? _accountId;
                  _pocketId = null;
                  _excludeFromBalance = false;
                  _creditCardAccountId = null;
                  return;
                }
                _advanceCardId = null;
                _accountId = v;
                if (_destinationAccountId == v) {
                  _destinationAccountId = null;
                }
                _pocketId = null;
                // A card PURCHASE is booked on the card's own account, so drop
                // the card if it does not belong to the new account. A card
                // PAYMENT is funded from any non-credit account: the card
                // never belongs to the source, so it must be kept.
                if (_paidWithCreditCard &&
                    _creditCardAccountId != null &&
                    v != null) {
                  final cardBelongsToNewAccount = cards.any(
                    (card) =>
                        card['id'] == _creditCardAccountId &&
                        card['account_id'] == v,
                  );
                  if (!cardBelongsToNewAccount) {
                    _creditCardAccountId = null;
                  }
                }
              }),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDestinationAccountSelector(
    List<dynamic> accounts,
    NumberFormat currency,
  ) {
    final pocketsAsync = _accountId != null
        ? ref.watch(pocketsProvider(_accountId!))
        : const AsyncValue<List<dynamic>>.data([]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cuenta Destino',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _advanceCardId == null
              ? 'A donde envías el dinero'
              : 'El banco recibe el dinero y la tarjeta queda debiendo el mismo valor',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          decoration: BoxDecoration(
            color: context.surface,
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: ValueKey(_destinationAccountId),
              value: _destinationAccountId,
              isExpanded: true,
              items: accounts
                  .where((a) => _advanceCardId != null || a.id != _accountId)
                  .map(
                    (a) => DropdownMenuItem<String>(
                      value: a.id as String,
                      child: Text('${a.name} (${currency.format(a.balance)})'),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _destinationAccountId = v;
                _pocketId = null;
              }),
            ),
          ),
        ),
        if (_destinationAccountId != null && _advanceCardId == null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Bolsillo (opcional)',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Transferir a un bolsillo específico',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            decoration: BoxDecoration(
              color: context.surface,
              borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String?>(
                // A stored pocket that has not loaded yet is kept in the form
                // state; the dropdown only shows it once it is in the items.
                value:
                    pocketsAsync.valueOrNull?.any((p) => p.id == _pocketId) ??
                        false
                    ? _pocketId
                    : null,
                isExpanded: true,
                hint: const Text('Sin bolsillo'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Sin bolsillo'),
                  ),
                  ...pocketsAsync.when(
                    data: (pockets) => pockets.map(
                      (p) => DropdownMenuItem<String?>(
                        value: p.id as String,
                        child: Text(
                          '${p.name} (${currency.format(p.balance)})',
                        ),
                      ),
                    ),
                    loading: () => [],
                    error: (e, s) => [],
                  ),
                ],
                onChanged: (v) => setState(() => _pocketId = v),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildExcludeFromBalanceSwitch(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.warning.withValues(alpha: 0.18)
                  : AppColors.warningLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.money_off, color: AppColors.warning, size: 20),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No afectar saldo',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                Text(
                  _isEditing
                      ? _lockedOnEdit
                      : 'Regístralo en el historial pero no descuentes dinero',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          Switch(
            value: _excludeFromBalance,
            onChanged: (_paidWithCreditCard || _isEditing)
                ? null
                : (bool value) {
                    setState(() => _excludeFromBalance = value);
                  },
            activeTrackColor: AppColors.primary,
            thumbColor: WidgetStateProperty.all(Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildPayCreditCardDebtSwitch(bool isDark, List<Account> accounts) {
    final creditCardsAsync = ref.watch(creditCardsWithDebtProvider);
    // Read the data if present; loading/error are surfaced by the status footer
    // below instead of being silently coerced to an empty list.
    final filteredCreditCards =
        creditCardsAsync.valueOrNull ?? <Map<String, dynamic>>[];
    final dropdownValue =
        filteredCreditCards.any((c) => c['id'] == _creditCardAccountId)
        ? _creditCardAccountId
        : null;
    final payableAccounts = payableSourceAccounts(accounts);
    final noCards = creditCardsAsync.hasValue && filteredCreditCards.isEmpty;
    final noPayableAccount = payableAccounts.isEmpty;
    // Paying a card needs a card and a non-credit source. Without them the
    // toggle is disabled (and says why) instead of falling back to a plain
    // expense. Edits can never flip it: the server fixes what a row is.
    final canTurnOn =
        !_isEditing && filteredCreditCards.isNotEmpty && !noPayableAccount;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.warning.withValues(alpha: 0.18)
                      : AppColors.warningLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.credit_card,
                  color: AppColors.warning,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pagar Tarjeta de Crédito',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      _isEditing
                          ? _lockedOnEdit
                          : 'Descarta saldo, registra como pago de deuda',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _payingCreditCard,
                onChanged: (!_payingCreditCard && !canTurnOn) || _isEditing
                    ? null
                    : (bool value) {
                        setState(() {
                          _payingCreditCard = value;
                          if (_payingCreditCard) {
                            _paidWithCreditCard = false;
                            _excludeFromBalance = false;
                            // A payment is always personal and is paid from a
                            // non-credit account.
                            _context = 'personal';
                            _selectionValue = 'static:GastoGeneral';
                            _creditCardAccountId =
                                filteredCreditCards.first['id'] as String?;
                            if (!payableAccounts.any(
                              (a) => a.id == _accountId,
                            )) {
                              _accountId = payableAccounts.first.id;
                            }
                          } else {
                            _creditCardAccountId = null;
                            _selectionValue = null;
                          }
                        });
                      },
                activeTrackColor: AppColors.warning,
                thumbColor: WidgetStateProperty.all(Colors.white),
              ),
            ],
          ),
          if (_payingCreditCard && filteredCreditCards.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceVariantDark.withValues(alpha: 0.5)
                    : AppColors.backgroundLight,
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                border: Border.all(
                  color: isDark ? AppColors.borderDark : AppColors.borderLight,
                ),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: ValueKey('pay_tc_select_$dropdownValue'),
                  value: dropdownValue,
                  isExpanded: true,
                  hint: const Text('Seleccionar tarjeta'),
                  items: filteredCreditCards.map<DropdownMenuItem<String>>((
                    card,
                  ) {
                    final debt =
                        (card['total_debt'] as num?)?.toDouble() ?? 0.0;
                    final debtStr = NumberFormat.currency(
                      symbol: '\$',
                      decimalDigits: 0,
                    ).format(debt);
                    return DropdownMenuItem<String>(
                      value: card['id'] as String,
                      child: Text('${card['title']} ($debtStr)'),
                    );
                  }).toList(),
                  onChanged: _isEditing
                      ? null
                      : (String? value) {
                          setState(() {
                            _creditCardAccountId = value;
                          });
                        },
                ),
              ),
            ),
          ],
          if (noPayableAccount && !_isEditing && !_payingCreditCard)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                'No hay cuentas disponibles para realizar el pago',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.warning,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          _creditCardStatusFooter(
            creditCardsAsync,
            _payingCreditCard ||
                ((noCards || creditCardsAsync.hasError) && !_isEditing),
          ),
        ],
      ),
    );
  }

  Widget _buildCreditCardSwitch(bool isDark) {
    final filteredCreditCardsAsync = ref.watch(creditCardsWithDebtProvider);
    final filteredCreditCards =
        filteredCreditCardsAsync.valueOrNull ?? <Map<String, dynamic>>[];
    final dropdownValue =
        filteredCreditCards.any((c) => c['id'] == _creditCardAccountId)
        ? _creditCardAccountId
        : null;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.info.withValues(alpha: 0.18)
                      : AppColors.infoLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.credit_card, color: AppColors.info, size: 20),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pagado con Tarjeta de Crédito',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      _isEditing
                          ? _lockedOnEdit
                          : 'No descuenta saldo, cuenta para DIAN',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _paidWithCreditCard,
                onChanged: _isEditing
                    ? null
                    : (bool value) {
                        setState(() {
                          _paidWithCreditCard = value;
                          if (_paidWithCreditCard) {
                            _payingCreditCard = false;
                            _excludeFromBalance = true;
                            if (filteredCreditCards.isNotEmpty) {
                              _creditCardAccountId =
                                  filteredCreditCards.first['id'] as String?;
                            }
                          } else {
                            _creditCardAccountId = null;
                            _selectionValue = null;
                          }
                        });
                      },
                activeTrackColor: AppColors.primary,
                thumbColor: WidgetStateProperty.all(Colors.white),
              ),
            ],
          ),
          if (_paidWithCreditCard && filteredCreditCards.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceVariantDark.withValues(alpha: 0.5)
                    : AppColors.backgroundLight,
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                border: Border.all(
                  color: isDark ? AppColors.borderDark : AppColors.borderLight,
                ),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: ValueKey('tc_select_$dropdownValue'),
                  value: dropdownValue,
                  isExpanded: true,
                  hint: const Text('Seleccionar tarjeta'),
                  items: filteredCreditCards.map<DropdownMenuItem<String>>((
                    card,
                  ) {
                    final debt =
                        (card['total_debt'] as num?)?.toDouble() ?? 0.0;
                    final debtStr = NumberFormat.currency(
                      symbol: '\$',
                      decimalDigits: 0,
                    ).format(debt);
                    return DropdownMenuItem<String>(
                      value: card['id'] as String,
                      child: Text('${card['title']} ($debtStr)'),
                    );
                  }).toList(),
                  onChanged: (String? value) {
                    setState(() {
                      _creditCardAccountId = value;
                      // Auto-seleccionar la cuenta de la tarjeta
                      if (value != null) {
                        final selectedCard = filteredCreditCards.firstWhere(
                          (c) => c['id'] == value,
                          orElse: () => filteredCreditCards.first,
                        );
                        _accountId = selectedCard['account_id'] as String?;
                      }
                    });
                  },
                ),
              ),
            ),
          ],
          if (_paidWithCreditCard && _creditCardAccountId != null) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                const Text('Cuotas: '),
                const SizedBox(width: AppSpacing.sm),
                DropdownButton<int>(
                  value: _installments,
                  items: List.generate(24, (i) => i + 1)
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) => setState(() => _installments = v ?? 1),
                ),
              ],
            ),
          ],
          _creditCardStatusFooter(
            filteredCreditCardsAsync,
            _paidWithCreditCard,
          ),
        ],
      ),
    );
  }

  // Footer that distinguishes "no cards" from "still loading" / "failed to load",
  // so a transient failure no longer masquerades as "no hay tarjetas".
  Widget _creditCardStatusFooter(
    AsyncValue<List<Map<String, dynamic>>> cardsAsync,
    bool toggleOn,
  ) {
    if (!toggleOn) return const SizedBox.shrink();
    return cardsAsync.when(
      data: (cards) {
        if (cards.isNotEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'No hay tarjetas de crédito registradas en la bóveda',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.warning,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      },
      loading: () => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              'Cargando tarjetas...',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'No se pudieron cargar las tarjetas',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.expense,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                ref.invalidate(accountsListProvider);
                ref.invalidate(creditCardsWithDebtProvider);
              },
              child: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubmitButton(bool isEditing, bool isDark) {
    Color buttonColor;
    if (_type == 'expense') {
      buttonColor = AppColors.expense;
    } else if (_type == 'income') {
      buttonColor = AppColors.income;
    } else {
      buttonColor = AppColors.investment;
    }

    return Container(
      height: 56,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
        gradient: LinearGradient(
          colors: [buttonColor, buttonColor.withValues(alpha: 0.8)],
        ),
        boxShadow: [
          BoxShadow(
            color: buttonColor.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: _submit,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
          ),
        ),
        child: Text(
          isEditing ? 'Actualizar Transacción' : 'Guardar Transacción',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      locale: const Locale('es', 'ES'),
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  /// Pays a card through [PayCreditCardUseCase], the same path as the vault
  /// "Pagar Tarjeta" dialog. It NEVER falls back to a plain expense: when the
  /// use case rejects the payment the form stays open with the reason.
  Future<void> _submitCardPayment() async {
    final cards =
        ref.read(creditCardsWithDebtProvider).valueOrNull ??
        const <Map<String, dynamic>>[];
    final cardId = cards.any((c) => c['id'] == _creditCardAccountId)
        ? _creditCardAccountId
        : null;
    final accounts =
        ref.read(accountsListProvider).valueOrNull ?? const <Account>[];
    final source = accounts.where((a) => a.id == _accountId).firstOrNull;

    final result = await ref.read(payCreditCardUseCaseProvider)(
      vaultCardId: cardId,
      amount: _amount,
      sourceAccount: source,
      date: _date,
      description: _description,
    );
    if (!mounted) return;

    switch (result) {
      case PayCreditCardFailure(:final message):
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      case PayCreditCardSuccess():
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Pago registrado')));
        invalidateAfterCardPayment(ref);
        try {
          if (mounted) context.pop();
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Error: $e')));
          }
        }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    _formKey.currentState!.save();

    final edited = widget.transactionToEdit;
    if (edited == null && _payingCreditCard && _type == 'expense') {
      await _submitCardPayment();
      return;
    }

    String finalCategory = 'General';
    String? finalBudgetId;

    if (_selectionValue != null) {
      if (_selectionValue!.startsWith("budget:")) {
        finalBudgetId = _selectionValue!.split(":")[1];
        final householdAsync = ref.read(householdProvider);
        final String? targetAuthId = _context == 'household'
            ? householdAsync.valueOrNull?.id
            : null;
        final budgets = await ref.read(
          budgetsListProvider(targetAuthId).future,
        );
        final budget = budgets.firstWhere(
          (b) => b.id == finalBudgetId,
          orElse: () => Budget(
            id: '',
            userId: '',
            category: 'General',
            limitAmount: 0,
            period: '',
          ),
        );
        finalCategory = budget.category;
      } else {
        finalCategory = _selectionValue!.split(":")[1];
      }
    } else {
      finalCategory = _type == 'transfer' ? 'Transferencia' : 'General';
    }

    // Edits keep the stored context: the server never rewrites it.
    final contextForTx = edited?.context ?? _context;
    String? finalHouseholdId;
    if (edited != null) {
      finalHouseholdId = edited.householdId;
    } else if (_context == 'household') {
      final householdAsync = ref.read(householdProvider);
      if (householdAsync.value != null) {
        finalHouseholdId = householdAsync.value!.id;
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No tienes un hogar configurado.')),
          );
        }
        return;
      }
    }

    if (_type == 'transfer' &&
        (_destinationAccountId == null || _destinationAccountId!.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Elige la cuenta destino')),
        );
      }
      return;
    }

    final cardForTx = _type == 'transfer' && _advanceCardId != null
        ? _advanceCardId
        : _type == 'expense' && _paidWithCreditCard
        ? _creditCardAccountId
        : null;

    try {
      if (edited != null) {
        final isCanonicalPayment = _isCanonicalCardPayment(edited);
        // The server keeps the balance classification, the card-purchase flag
        // and the context of the stored row, so the payload carries them as
        // they are (the form shows those controls locked).
        final toUpdate = Transaction(
          id: edited.id,
          accountId: _accountId!,
          amount: _amount,
          type: _type,
          category: isCanonicalPayment ? edited.category : finalCategory,
          description: _description,
          date: _date,
          context: contextForTx,
          householdId: finalHouseholdId,
          budgetId: isCanonicalPayment ? null : finalBudgetId,
          destinationAccountId: _destinationAccountId,
          pocketId: _pocketId,
          userId: edited.userId,
          excludeFromBalance: edited.excludeFromBalance,
          paidWithCreditCard: isCanonicalPayment
              ? false
              : _type == 'expense'
              ? edited.paidWithCreditCard
              : false,
          creditCardAccountId: null,
          vaultCardId: isCanonicalPayment ? edited.vaultCardId : cardForTx,
          installments: isCanonicalPayment
              ? 1
              : edited.paidWithCreditCard
              ? _installments
              : 1,
        );

        await ref
            .read(transactionRepositoryProvider)
            .updateTransaction(toUpdate);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Transacción actualizada')),
          );
        }
      } else {
        await ref
            .read(transactionRepositoryProvider)
            .createTransaction(
              accountId: _accountId!,
              amount: _amount,
              type: _type,
              category: finalCategory,
              description: _description,
              date: _date,
              context: _context,
              householdId: finalHouseholdId,
              budgetId: finalBudgetId,
              destinationAccountId: _destinationAccountId,
              pocketId: _pocketId,
              excludeFromBalance: _excludeFromBalance,
              paidWithCreditCard: _type == 'expense'
                  ? _paidWithCreditCard
                  : false,
              creditCardAccountId: null,
              vaultCardId: cardForTx,
              installments: _paidWithCreditCard ? _installments : 1,
            );
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Transacción creada')));
        }
      }

      // Every create/update moves money: refresh the tx effect set. A card
      // purchase (or a cash advance) also moves card debt, which is keyed by
      // the card's OWNER account, so refresh the debt rollups too.
      final debtChanged =
          (_type == 'expense' && _paidWithCreditCard) || cardForTx != null;
      invalidateAfterMutation(
        ref,
        scope: {
          DataMutation.txEffects,
          if (debtChanged) DataMutation.debtEffects,
        },
      );

      if (mounted) {
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }
}
