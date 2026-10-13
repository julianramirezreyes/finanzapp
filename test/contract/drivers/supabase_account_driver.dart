import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../account_contract.dart';

/// Drives [SupabaseAccountRepository] through a [FakeSupabaseHttp] transport.
class SupabaseAccountDriver implements AccountContractDriver {
  @override
  String get name => 'SupabaseAccountRepository';

  @override
  String? get skipReason => null;

  Future<AccountRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseAccountRepository(fake.client);
  }

  @override
  Future<AccountRepository> withAccounts(List<Account> accounts) =>
      _repo(FakeResponse.json(accounts.map((a) => a.toJson()).toList()));

  @override
  Future<AccountRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
