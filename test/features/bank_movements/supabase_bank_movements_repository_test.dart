import 'package:finanzapp_v2/features/bank_movements/data/supabase_bank_movements_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _bank = '22222222-2222-2222-2222-222222222222';

Map<String, dynamic> _tx(String id) => {
  'id': id,
  'account_id': _bank,
  'amount': 1000,
  'type': 'expense',
  'category': 'Mercado',
  'description': 'x',
  'date': '2026-12-10T15:00:00+00:00',
  'context': 'personal',
};

Future<(FakeSupabaseHttp, SupabaseBankMovementsRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseBankMovementsRepository(fake.client));
}

void main() {
  test('bank transactions filter source OR destination account', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([_tx('a'), _tx('b')]),
    ]);

    final list = await repo.getBankTransactions(_bank);

    final req = fake.lastRequest;
    expect(req.method, 'GET');
    expect(req.path, '/rest/v1/finanzapp_transactions');
    expect(
      req.query['or'],
      '(account_id.eq.$_bank,destination_account_id.eq.$_bank)',
    );
    expect(req.query['order'], startsWith('date.desc'));
    expect(list.map((t) => t.id), ['a', 'b']);
  });

  test('pages until a short page arrives', () async {
    final full = [for (var i = 0; i < 500; i++) _tx('t$i')];
    final (fake, repo) = await _signedIn([
      FakeResponse.json(full),
      FakeResponse.json([_tx('last')]),
    ]);

    final list = await repo.getBankTransactions(_bank);

    expect(list.length, 501);
    expect(fake.requests.length, 2);
    String rangeOf(CapturedSupabaseRequest r) =>
        r.headers['range'] ??
        '${r.query['offset']}-${int.parse(r.query['limit']!) + int.parse(r.query['offset']!) - 1}';
    expect(rangeOf(fake.requests[0]), '0-499');
    expect(rangeOf(fake.requests[1]), '500-999');
  });

  test('card transactions use an in filter; empty ids skip the call', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([_tx('c')]),
    ]);

    expect(await repo.getCardTransactions(const []), isEmpty);
    expect(fake.requests, isEmpty);

    final list = await repo.getCardTransactions(['c1', 'c2']);
    expect(fake.lastRequest.query['vault_card_id'], 'in.("c1","c2")');
    expect(list.single.id, 'c');
  });

  test('bank cards include archived ones and read credit type', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([
        {
          'id': 'c1',
          'account_id': _bank,
          'title': 'Visa',
          'is_card': true,
          'data': '{"card_type":"credit"}',
          'deleted_at': '2026-01-01T00:00:00+00:00',
        },
        {
          'id': 'c2',
          'account_id': _bank,
          'title': 'Debito',
          'is_card': true,
          'data': '{}',
          'deleted_at': null,
        },
      ]),
    ]);

    final cards = await repo.getBankCards(_bank);

    expect(fake.lastRequest.query['account_id'], 'eq.$_bank');
    expect(fake.lastRequest.query['is_card'], 'eq.true');
    expect(fake.lastRequest.query.containsKey('deleted_at'), isFalse);
    expect(cards[0].archived, isTrue);
    expect(cards[0].isCredit, isTrue);
    expect(cards[1].isCredit, isFalse);
  });
}
