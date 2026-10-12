import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

PostgrestException _pg(String code, [String message = 'raw db message']) =>
    PostgrestException(message: message, code: code);

void main() {
  group('mapPostgrestError by code', () {
    final table = <String, Type>{
      'FZ400': ValidationFailure,
      'FZ401': UnauthenticatedFailure,
      'FZ403': ForbiddenFailure,
      'FZ404': NotFoundFailure,
      'FZ409': ConflictFailure,
      'FZ412': HasMovementsFailure,
      'FZ423': PeriodClosedFailure,
      'PGRST301': UnauthenticatedFailure,
      'PGRST116': NotFoundFailure,
      '42501': ForbiddenFailure,
      '23514': ValidationFailure,
      '23503': ValidationFailure,
      '23502': ValidationFailure,
      '22P02': ValidationFailure,
      '23505': ConflictFailure,
    };

    table.forEach((code, expected) {
      test('$code -> $expected', () {
        expect(mapPostgrestError(_pg(code)).runtimeType, expected);
      });
    });
  });

  group('messages', () {
    test('FZ codes carry the Spanish SQL message', () {
      final failure = mapPostgrestError(_pg('FZ409', 'El orden cambió'));
      expect(failure.message, 'El orden cambió');
    });

    test('FZ code with an empty message uses a default', () {
      expect(mapPostgrestError(_pg('FZ403', '')).message, isNotEmpty);
    });

    test('standard SQLSTATE never exposes the database text', () {
      const raw =
          'new row violates check constraint "finanzapp_transactions_amount_check"';
      final failure = mapPostgrestError(_pg('23514', raw));
      expect(failure.message, isNot(contains('finanzapp_transactions')));
      expect(failure.message, isNotEmpty);
      expect(failure.cause, isA<PostgrestException>());
    });

    test('unknown db error maps to a generic message without SQL text', () {
      const raw = 'relation "finanzapp_accounts" does not exist';
      final failure = mapPostgrestError(_pg('42P01', raw));
      expect(failure, isA<UnknownFailure>());
      expect(failure.message, isNot(contains('finanzapp_accounts')));
      expect(failure.message, isNotEmpty);
    });

    test('postgrest error without a code is unknown', () {
      final failure = mapPostgrestError(
        const PostgrestException(message: 'boom'),
      );
      expect(failure, isA<UnknownFailure>());
    });
  });

  group('non-postgrest errors', () {
    test('AuthException -> UnauthenticatedFailure', () {
      expect(
        mapPostgrestError(const AuthException('JWT expired')),
        isA<UnauthenticatedFailure>(),
      );
    });

    test('retryable auth fetch error -> NetworkFailure', () {
      expect(
        mapPostgrestError(AuthRetryableFetchException(message: 'offline')),
        isA<NetworkFailure>(),
      );
    });

    test('SocketException -> NetworkFailure', () {
      expect(
        mapPostgrestError(const SocketException('no route')),
        isA<NetworkFailure>(),
      );
    });

    test('TimeoutException -> NetworkFailure', () {
      expect(
        mapPostgrestError(TimeoutException('slow')),
        isA<NetworkFailure>(),
      );
    });

    test('anything else -> UnknownFailure keeping the cause', () {
      final error = StateError('x');
      final failure = mapPostgrestError(error);
      expect(failure, isA<UnknownFailure>());
      expect(failure.cause, same(error));
    });
  });
}
