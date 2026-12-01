import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/trades/data/supabase_trade_repository.dart';
import 'package:finanzapp_v2/features/trades/domain/trade_item.dart';
import 'package:finanzapp_v2/features/trades/domain/trade_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/trades/domain/trade_item.dart';

final tradeRepositoryProvider = Provider<TradeRepository>((ref) {
  return SupabaseTradeRepository(ref.watch(supabaseClientProvider));
});

final tradeItemsProvider = FutureProvider<List<TradeItem>>((ref) async {
  return ref.watch(tradeRepositoryProvider).list();
});
