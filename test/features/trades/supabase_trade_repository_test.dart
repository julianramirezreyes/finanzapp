import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/trades/data/supabase_trade_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> _row({
  String id = 't-1',
  String name = 'Xbox Series',
  num cost = 2900000,
  String purchasedOn = '2026-11-03',
  String? soldOn,
  num? salePrice,
}) => {
  'id': id,
  'name': name,
  'cost': cost,
  'purchased_on': purchasedOn,
  'sold_on': soldOn,
  'sale_price': salePrice,
};

Future<(FakeSupabaseHttp, SupabaseTradeRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseTradeRepository(fake.client));
}

void main() {
  test('list reads fz_list_trade_items', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([
        _row(),
        _row(
          id: 't-2',
          name: 'Consola',
          cost: 0,
          soldOn: '2026-11-03',
          salePrice: 2400000,
        ),
      ]),
    ]);

    final items = await repo.list();

    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_trade_items');
    expect(fake.lastRequest.body, anyOf(isNull, isEmpty));
    expect(items.first.name, 'Xbox Series');
    expect(items.first.isSold, isFalse);
    expect(items.last.profit, 2400000);
  });

  test('purchase sends the chosen date and sell sends the price', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json(_row()),
      FakeResponse.json(_row(soldOn: '2026-11-10', salePrice: 3200000)),
    ]);

    await repo.createPurchase(
      name: 'Xbox Series',
      cost: 2900000,
      purchasedOn: DateTime(2026, 11, 3),
    );
    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_trade_purchase');
    expect(fake.lastRequest.json['p'], {
      'name': 'Xbox Series',
      'cost': 2900000,
      'purchased_on': '2026-11-03',
    });

    await repo.sell(
      id: 't-1',
      soldOn: DateTime(2026, 11, 10),
      salePrice: 3200000,
    );
    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_sell_trade_item');
    expect(fake.lastRequest.json, {
      'p_id': 't-1',
      'p': {'sold_on': '2026-11-10', 'sale_price': 3200000},
    });
  });

  test('a sale created on the spot sends cost and sale price only', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json(
        _row(
          name: 'Consola',
          cost: 0,
          soldOn: '2026-11-03',
          salePrice: 2400000,
        ),
      ),
    ]);

    await repo.createSale(
      name: 'Consola',
      cost: 0,
      soldOn: DateTime(2026, 11, 3),
      salePrice: 2400000,
    );

    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_trade_sale');
    expect(fake.lastRequest.json['p'], {
      'name': 'Consola',
      'cost': 0,
      'sold_on': '2026-11-03',
      'sale_price': 2400000,
    });
  });

  test('update and investment send the product id and the amount', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json(_row(name: 'PC')),
      FakeResponse.json(_row(name: 'PC')),
    ]);

    await repo.update(
      id: 't-1',
      name: 'PC gamer',
      cost: 3000000,
      purchasedOn: DateTime(2024, 10, 20),
      description: 'MSI GS75',
    );
    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_trade_item');
    expect(fake.lastRequest.json, {
      'p_id': 't-1',
      'p': {
        'name': 'PC gamer',
        'cost': 3000000,
        'purchased_on': '2024-10-20',
        'description': 'MSI GS75',
        'sold_on': null,
        'sale_price': null,
      },
    });

    await repo.addInvestment(
      itemId: 't-1',
      note: 'Ventiladores',
      amount: 80000,
      investedOn: DateTime(2026, 11, 3),
    );
    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_add_trade_investment');
    expect(fake.lastRequest.json['p'], {
      'note': 'Ventiladores',
      'amount': 80000,
      'invested_on': '2026-11-03',
    });
  });

  test('FZ409 is a conflict and offline is a network failure', () async {
    final (_, conflict) = await _signedIn([
      FakeResponse.error(
        409,
        code: 'FZ409',
        message: 'Este producto ya se vendió',
      ),
    ]);
    await expectLater(
      conflict.sell(id: 't-1', soldOn: DateTime(2026, 11, 3), salePrice: 1),
      throwsA(isA<ConflictFailure>()),
    );

    final (_, offline) = await _signedIn([
      FakeResponse.transportError(const SocketException('offline')),
    ]);
    await expectLater(offline.list(), throwsA(isA<NetworkFailure>()));
  });
}
