import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/trades/domain/trade_item.dart';
import 'package:finanzapp_v2/features/trades/domain/trade_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase implementation of [TradeRepository].
///
/// `authenticated` cannot write `finanzapp_trade_items`. Every call goes
/// through `fz_*` and the caller is `auth.uid()` on the server.
class SupabaseTradeRepository implements TradeRepository {
  SupabaseTradeRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  List<TradeItem> _parse(dynamic result) {
    if (result == null) return const <TradeItem>[];
    return [
      for (final row in result as List)
        TradeItem.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<TradeItem>> list() => _call(() async {
    final result = await _client.rpc<dynamic>('fz_list_trade_items');
    return _parse(result);
  });

  @override
  Future<void> createPurchase({
    required String name,
    required double cost,
    required DateTime purchasedOn,
    String currency = 'COP',
    double? amountUsd,
    double? fxRate,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_trade_purchase',
      params: {
        'p': {
          'name': name,
          'cost': cost,
          'purchased_on': tradeDateIso(purchasedOn),
          ..._usdFields(
            currency: currency,
            amountUsd: amountUsd,
            fxRate: fxRate,
          ),
        },
      },
    );
  });

  @override
  Future<void> sell({
    required String id,
    required DateTime soldOn,
    required double salePrice,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_sell_trade_item',
      params: {
        'p_id': id,
        'p': {'sold_on': tradeDateIso(soldOn), 'sale_price': salePrice},
      },
    );
  });

  @override
  Future<void> createSale({
    required String name,
    required double cost,
    required DateTime soldOn,
    required double salePrice,
    String currency = 'COP',
    double? amountUsd,
    double? fxRate,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_trade_sale',
      params: {
        'p': {
          'name': name,
          'cost': cost,
          'sold_on': tradeDateIso(soldOn),
          'sale_price': salePrice,
          ..._usdFields(
            currency: currency,
            amountUsd: amountUsd,
            fxRate: fxRate,
          ),
        },
      },
    );
  });

  @override
  Future<void> delete(String id) => _call(() async {
    await _client.rpc<dynamic>('fz_delete_trade_item', params: {'p_id': id});
  });

  @override
  Future<void> update({
    required String id,
    required String name,
    required double cost,
    required DateTime purchasedOn,
    required String description,
    DateTime? soldOn,
    double? salePrice,
    String currency = 'COP',
    double? amountUsd,
    double? fxRate,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_update_trade_item',
      params: {
        'p_id': id,
        'p': {
          'name': name,
          'cost': cost,
          'purchased_on': tradeDateIso(purchasedOn),
          'description': description,
          'sold_on': soldOn == null ? null : tradeDateIso(soldOn),
          'sale_price': salePrice,
          ..._usdFields(
            currency: currency,
            amountUsd: amountUsd,
            fxRate: fxRate,
          ),
        },
      },
    );
  });

  @override
  Future<void> addInvestment({
    required String itemId,
    required String note,
    required double amount,
    required DateTime investedOn,
  }) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_add_trade_investment',
      params: {
        'p_id': itemId,
        'p': {
          'note': note,
          'amount': amount,
          'invested_on': tradeDateIso(investedOn),
        },
      },
    );
  });

  Map<String, dynamic> _usdFields({
    required String currency,
    required double? amountUsd,
    required double? fxRate,
  }) {
    if (currency != 'USD') return const {};
    return {'currency': 'USD', 'amount_usd': amountUsd, 'fx_rate': fxRate};
  }

  @override
  Future<void> deleteInvestment(String id) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_delete_trade_investment',
      params: {'p_id': id},
    );
  });
}
