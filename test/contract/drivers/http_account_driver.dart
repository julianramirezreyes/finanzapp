import 'package:finanzapp_v2/features/accounts/data/http_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../account_contract.dart';

/// Drives [HttpAccountRepository] through a [FakeDioAdapter] transport.
class HttpAccountDriver implements AccountContractDriver {
  @override
  String get name => 'HttpAccountRepository';

  @override
  String? get skipReason => null;

  @override
  AccountRepository withAccounts(List<Account> accounts) {
    final adapter = FakeDioAdapter(
      statusCode: 200,
      responseList: accounts.map((a) => a.toJson()).toList(),
    );
    return HttpAccountRepository(buildFakeDio(adapter));
  }

  @override
  AccountRepository failing() {
    final adapter = FakeDioAdapter(statusCode: 500, responseJson: {});
    return HttpAccountRepository(buildFakeDio(adapter));
  }
}
