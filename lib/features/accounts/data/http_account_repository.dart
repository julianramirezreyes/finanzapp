import 'package:dio/dio.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

/// Go API (Dio) implementation of [AccountRepository].
class HttpAccountRepository implements AccountRepository {
  final Dio _dio;

  HttpAccountRepository(this._dio);

  @override
  Future<List<Account>> getAccounts() async {
    try {
      final response = await _dio.get('/accounts');
      final List data = response.data;
      return data.map((json) => Account.fromJson(json)).toList();
    } catch (e) {
      throw Exception('Failed to fetch accounts: $e');
    }
  }

  @override
  Future<void> createAccount(
    String name,
    String type,
    String currency,
    double initialBalance, {
    bool includeInNetWorth = true,
  }) async {
    try {
      await _dio.post(
        '/accounts',
        data: {
          'name': name,
          'type': type,
          'currency': currency,
          'initial_balance': initialBalance,
          'include_in_net_worth': includeInNetWorth,
        },
      );
    } catch (e) {
      throw Exception('Failed to create account: $e');
    }
  }

  @override
  Future<void> updateAccount(Account account) async {
    try {
      await _dio.put(
        '/accounts/${account.id}',
        data: {
          'name': account.name,
          'type': account.type,
          'currency': account.currency,
          'include_in_net_worth': account.includeInNetWorth,
          'cutoff_day': account.cutoffDay,
        },
      );
    } catch (e) {
      throw Exception('Failed to update account: $e');
    }
  }

  @override
  Future<void> reorderAccounts(List<Account> accounts) async {
    try {
      final items = accounts
          .asMap()
          .entries
          .map((e) => {'id': e.value.id, 'order': e.key})
          .toList();

      await _dio.post('/accounts/reorder', data: items);
    } catch (e) {
      throw Exception('Failed to reorder accounts: $e');
    }
  }

  @override
  Future<void> deleteAccount(String accountId) async {
    try {
      await _dio.delete('/accounts/$accountId');
    } catch (e) {
      throw Exception('Failed to delete account: $e');
    }
  }

  @override
  Future<Map<String, dynamic>> getDebtSummary(String accountId) async {
    try {
      final response = await _dio.get('/accounts/$accountId/debt');
      return response.data as Map<String, dynamic>;
    } catch (e) {
      throw Exception('Failed to fetch debt summary: $e');
    }
  }

  @override
  Future<Map<String, dynamic>> getAccountWithPockets(String accountId) async {
    try {
      final response = await _dio.get('/accounts/$accountId');
      return response.data as Map<String, dynamic>;
    } catch (e) {
      throw Exception('Failed to fetch account with pockets: $e');
    }
  }
}
