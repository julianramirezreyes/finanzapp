import 'package:finanzapp_v2/features/transactions/data/http_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../transaction_contract.dart';

/// Drives [HttpTransactionRepository] through a [FakeDioAdapter] transport.
class HttpTransactionDriver implements TransactionContractDriver {
  @override
  String get name => 'HttpTransactionRepository';

  @override
  String? get skipReason => null;

  TransactionRepository _repo(FakeDioAdapter adapter) =>
      HttpTransactionRepository(buildFakeDio(adapter));

  @override
  Future<TransactionRepository> withTransactions(
    List<Transaction> transactions,
  ) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: transactions.map((t) => t.toJson()).toList(),
    ),
  );

  @override
  Future<TransactionRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  /// The Go API answers 400 with a plain error body for a locked period.
  @override
  Future<TransactionRepository> periodClosed() async => _repo(
    FakeDioAdapter(
      statusCode: 400,
      responseJson: {'error': 'cannot add transaction to a locked period'},
    ),
  );

  @override
  Future<TransactionRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseJson: {}));
}
