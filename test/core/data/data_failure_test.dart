import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DataFailure', () {
    test('toString returns the user-facing message', () {
      const failure = ConflictFailure('El orden cambió');
      expect(failure.toString(), 'El orden cambió');
      expect(failure.message, 'El orden cambió');
    });

    test('keeps the underlying cause', () {
      final cause = StateError('boom');
      final failure = UnknownFailure('Algo salió mal', cause: cause);
      expect(failure.cause, same(cause));
    });

    test('cause defaults to null', () {
      expect(const NetworkFailure('Sin conexión').cause, isNull);
    });

    test('every failure is an Exception', () {
      const DataFailure failure = ForbiddenFailure('No permitido');
      expect(failure, isA<Exception>());
    });

    test('switch over the sealed hierarchy is exhaustive', () {
      String label(DataFailure f) => switch (f) {
        UnauthenticatedFailure() => 'unauthenticated',
        ForbiddenFailure() => 'forbidden',
        NotFoundFailure() => 'notFound',
        ValidationFailure() => 'validation',
        ConflictFailure() => 'conflict',
        PeriodClosedFailure() => 'periodClosed',
        HasMovementsFailure() => 'hasMovements',
        NetworkFailure() => 'network',
        UnknownFailure() => 'unknown',
      };

      expect(label(const HasMovementsFailure('x')), 'hasMovements');
      expect(label(const PeriodClosedFailure('x')), 'periodClosed');
      expect(label(const UnauthenticatedFailure('x')), 'unauthenticated');
    });
  });
}
