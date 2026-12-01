import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_personal_income_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> _row({
  String id = 'inc-1',
  String name = 'Negocio',
  num amount = 800000,
  int order = 0,
}) => {'id': id, 'name': name, 'amount': amount, 'display_order': order};

Future<(FakeSupabaseHttp, SupabasePersonalIncomeRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabasePersonalIncomeRepository(fake.client));
}

void main() {
  test('list calls fz_list_personal_incomes and keeps order', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([
        _row(),
        _row(id: 'inc-2', name: 'Trabajo extra', amount: 200000, order: 1),
      ]),
    ]);

    final incomes = await repo.list();

    expect(fake.lastRequest.method, 'POST');
    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_list_personal_incomes');
    expect(fake.lastRequest.body, anyOf(isNull, isEmpty));
    expect(incomes.map((income) => income.name), ['Negocio', 'Trabajo extra']);
    expect(incomes.last.amount, 200000);
  });

  test('replace sends only name and amount, in list order', () async {
    final (fake, repo) = await _signedIn([
      FakeResponse.json([_row(name: 'Negocio')]),
    ]);

    await repo.replace(const [
      PersonalIncome(id: 'local', name: 'Negocio', amount: 800000),
      PersonalIncome(id: '', name: 'Trabajo extra', amount: 200000),
    ]);

    expect(fake.lastRequest.path, '/rest/v1/rpc/fz_replace_personal_incomes');
    expect(fake.lastRequest.json, {
      'p': [
        {'name': 'Negocio', 'amount': 800000},
        {'name': 'Trabajo extra', 'amount': 200000},
      ],
    });
  });

  test('FZ400 is a validation failure', () async {
    final (_, repo) = await _signedIn([
      FakeResponse.error(400, code: 'FZ400', message: 'Ponle un nombre'),
    ]);

    await expectLater(
      repo.replace(const [PersonalIncome(id: '', name: '', amount: 1)]),
      throwsA(isA<ValidationFailure>()),
    );
  });

  test('offline is a network failure', () async {
    final (_, repo) = await _signedIn([
      FakeResponse.transportError(const SocketException('offline')),
    ]);

    await expectLater(repo.list(), throwsA(isA<NetworkFailure>()));
  });
}
