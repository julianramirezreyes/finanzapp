import 'dart:async';

import 'package:finanzapp_v2/core/navigation/app_sections.dart';
import 'package:finanzapp_v2/features/accounts/presentation/accounts_screen.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:finanzapp_v2/features/auth/presentation/login_screen.dart';
import 'package:finanzapp_v2/features/auth/presentation/register_screen.dart';
import 'package:finanzapp_v2/features/dashboard/presentation/dashboard_screen.dart';
import 'package:finanzapp_v2/features/household/presentation/household_screen.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/dividend_comparator_screen.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/investment_tools_screen.dart';
import 'package:finanzapp_v2/features/transactions/presentation/transactions_screen.dart';
import 'package:finanzapp_v2/features/transactions/presentation/add_transaction_screen.dart';
import 'package:finanzapp_v2/features/budgets/presentation/financial_planning_screen.dart';
import 'package:finanzapp_v2/features/tax/presentation/tax_screen.dart';
import 'package:finanzapp_v2/features/assets/presentation/assets_screen.dart';
import 'package:finanzapp_v2/features/history/presentation/personal_history_screen.dart';
import 'package:finanzapp_v2/features/automation/presentation/recurring_payments_screen.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/bank_movements_screen.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/settings/presentation/settings_screen.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_detail_screen.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_purchase_screen.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_sale_screen.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_screen.dart';
import 'package:finanzapp_v2/features/splash/presentation/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // authState logic handled by GoRouterRefreshStream listening to supabase stream directly
  final supabase = ref.watch(supabaseClientProvider);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: GoRouterRefreshStream(supabase.auth.onAuthStateChange),
    redirect: (context, state) {
      final session = supabase.auth.currentSession;
      final isLoggedIn = session != null;
      final isLoginRoute = state.uri.path == '/login';
      final isRegisterRoute = state.uri.path == '/register';
      final isSplashRoute = state.uri.path == '/splash';

      // Don't redirect splash - let it handle navigation
      if (isSplashRoute) {
        return null;
      }

      if (!isLoggedIn && !isLoginRoute && !isRegisterRoute) {
        return '/login';
      }

      if (isLoggedIn && (isLoginRoute || isRegisterRoute)) {
        return '/';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(path: AppSections.resumen.path, builder: (context, state) => const DashboardScreen()),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: AppSections.cuentas.path,
        builder: (context, state) => const AccountsScreen(),
        routes: [
          GoRoute(
            path: ':id/vault',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              final extra = state.extra as Map<String, dynamic>?;
              final name = extra?['name'] as String? ?? 'Bóveda';
              // type/balance son opcionales: si vienen en extra los usamos, si
              // no, VaultScreen los resuelve vía accountsListProvider.
              final type = extra?['type'] as String?;
              final balance = (extra?['balance'] as num?)?.toDouble();
              return VaultScreen(
                accountId: id,
                accountName: name,
                accountType: type,
                accountBalance: balance,
              );
            },
          ),
          GoRoute(
            path: ':id/vault/movements',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              final extra = state.extra as Map<String, dynamic>?;
              final name = extra?['name'] as String? ?? 'Banco';
              return BankMovementsScreen(accountId: id, accountName: name);
            },
          ),
        ],
      ),
      GoRoute(
        path: AppSections.historial.path,
        builder: (context, state) => const TransactionsScreen(),
        routes: [
          GoRoute(
            path: 'add',
            builder: (context, state) {
              final tx = state.extra as Transaction?;
              return AddTransactionScreen(transactionToEdit: tx);
            },
          ),
        ],
      ),
      GoRoute(
        path: AppSections.hogar.path,
        builder: (context, state) => const HouseholdScreen(),
      ),
      GoRoute(
        path: AppSections.metas.path,
        builder: (context, state) => const FinancialPlanningScreen(),
      ),
      GoRoute(path: AppSections.declaracion.path, builder: (context, state) => const TaxScreen()),
      GoRoute(
        path: AppSections.activos.path,
        builder: (context, state) => const AssetsScreen(),
      ),
      GoRoute(
        path: AppSections.compraVenta.path,
        builder: (context, state) => const TradeScreen(),
      ),
      GoRoute(
        path: '/trades/purchase',
        builder: (context, state) => const TradePurchaseScreen(),
      ),
      GoRoute(
        path: '/trades/sale',
        builder: (context, state) => const TradeSaleScreen(),
      ),
      GoRoute(
        path: '/trades/item/:id',
        builder: (context, state) =>
            TradeDetailScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/history/personal',
        builder: (context, state) => const PersonalHistoryScreen(),
      ),
      GoRoute(
        path: AppSections.inversion.path,
        builder: (context, state) => const InvestmentToolsScreen(),
        routes: [
          GoRoute(
            path: 'dividends',
            builder: (context, state) => const DividendComparatorScreen(),
          ),
        ],
      ),
      GoRoute(
        path: AppSections.automatico.path,
        builder: (context, state) => const RecurringPaymentsScreen(),
      ),
      GoRoute(
        path: AppSections.configuracion.path,
        builder: (context, state) => const SettingsScreen(),
      ),
    ],
  );
});

class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(Stream<dynamic> stream) {
    notifyListeners();
    _subscription = stream.asBroadcastStream().listen(
      (dynamic _) => notifyListeners(),
    );
  }

  late final StreamSubscription<dynamic> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}
