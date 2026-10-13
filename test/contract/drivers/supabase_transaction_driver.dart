import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../transaction_contract.dart';

/// Drives [SupabaseTransactionRepository] through a [FakeSupabaseHttp]
/// transport.
class SupabaseTransactionDriver implements TransactionContractDriver {
  @override
  String get name => 'SupabaseTransactionRepository';

  @override
  String? get skipReason => null;

  Future<TransactionRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseTransactionRepository(fake.client);
  }

  /// The list RPCs answer with a JSON array shaped like the Go payload.
  @override
  Future<TransactionRepository> withTransactions(
    List<Transaction> transactions,
  ) => _repo(FakeResponse.json(transactions.map((t) => t.toJson()).toList()));

  /// Create, update and pay answer with the committed row; delete answers null.
  @override
  Future<TransactionRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<TransactionRepository> periodClosed() => _repo(
    FakeResponse.error(
      423,
      code: 'FZ423',
      message: 'El periodo está liquidado o bloqueado',
    ),
  );

  @override
  Future<TransactionRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
