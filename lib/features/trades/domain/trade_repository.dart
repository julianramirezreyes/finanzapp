import 'package:finanzapp_v2/features/trades/domain/trade_item.dart';

/// The caller's buy/sell ledger. Identity comes from the session, never from
/// the payload.
abstract interface class TradeRepository {
  Future<List<TradeItem>> list();

  Future<void> createPurchase({
    required String name,
    required double cost,
    required DateTime purchasedOn,
    String currency = 'COP',
    double? amountUsd,
    double? fxRate,
  });

  Future<void> sell({
    required String id,
    required DateTime soldOn,
    required double salePrice,
  });

  /// Creates a product that is already sold. The purchase date is the sale date.
  Future<void> createSale({
    required String name,
    required double cost,
    required DateTime soldOn,
    required double salePrice,
    String currency = 'COP',
    double? amountUsd,
    double? fxRate,
  });

  Future<void> delete(String id);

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
  });

  Future<void> addInvestment({
    required String itemId,
    required String note,
    required double amount,
    required DateTime investedOn,
  });

  Future<void> deleteInvestment(String id);
}
