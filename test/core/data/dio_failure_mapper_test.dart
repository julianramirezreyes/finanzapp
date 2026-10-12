import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/dio_failure_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _error({int? status, Object? data, DioExceptionType? type}) {
  final options = RequestOptions(path: '/x');
  return DioException(
    requestOptions: options,
    type:
        type ??
        (status == null
            ? DioExceptionType.connectionError
            : DioExceptionType.badResponse),
    response: status == null
        ? null
        : Response(requestOptions: options, statusCode: status, data: data),
  );
}

void main() {
  group('mapDioError', () {
    test('401 -> UnauthenticatedFailure', () {
      expect(mapDioError(_error(status: 401)), isA<UnauthenticatedFailure>());
    });

    test('403 -> ForbiddenFailure', () {
      expect(mapDioError(_error(status: 403)), isA<ForbiddenFailure>());
    });

    test('404 -> NotFoundFailure', () {
      expect(mapDioError(_error(status: 404)), isA<NotFoundFailure>());
    });

    test('409 -> ConflictFailure by default', () {
      expect(mapDioError(_error(status: 409)), isA<ConflictFailure>());
    });

    test('409 with a settled-period message -> PeriodClosedFailure', () {
      // Go answers 409 (not 400) for snapshot operations on a settled period.
      final failure = mapDioError(
        _error(
          status: 409,
          data: {'error': 'El periodo está liquidado y no admite cambios'},
        ),
      );
      expect(failure, isA<PeriodClosedFailure>());
      expect(failure.message, 'El periodo está liquidado y no admite cambios');
    });

    test('409 settled-period message loses to the has-movements call site', () {
      expect(
        mapDioError(
          _error(status: 409, data: {'error': 'periodo liquidado'}),
          conflictIsHasMovements: true,
        ),
        isA<HasMovementsFailure>(),
      );
    });

    test('409 -> HasMovementsFailure when the call site says so', () {
      final failure = mapDioError(
        _error(status: 409, data: {'error': 'La tarjeta tiene movimientos'}),
        conflictIsHasMovements: true,
      );
      expect(failure, isA<HasMovementsFailure>());
      expect(failure.message, 'La tarjeta tiene movimientos');
    });

    test('400 -> ValidationFailure', () {
      expect(
        mapDioError(_error(status: 400, data: {'error': 'Monto inválido'})),
        isA<ValidationFailure>(),
      );
    });

    test('400 with a locked-period message -> PeriodClosedFailure', () {
      final failure = mapDioError(
        _error(status: 400, data: 'cannot add transaction to a locked period'),
      );
      expect(failure, isA<PeriodClosedFailure>());
    });

    test('uses the server error message when present', () {
      final failure = mapDioError(
        _error(status: 403, data: {'error': 'No eres miembro del hogar'}),
      );
      expect(failure.message, 'No eres miembro del hogar');
    });

    test('falls back to a default Spanish message', () {
      expect(mapDioError(_error(status: 404)).message, isNotEmpty);
    });

    test('no response -> NetworkFailure', () {
      expect(mapDioError(_error()), isA<NetworkFailure>());
    });

    test('timeout -> NetworkFailure', () {
      expect(
        mapDioError(_error(type: DioExceptionType.receiveTimeout)),
        isA<NetworkFailure>(),
      );
    });

    test('500 -> UnknownFailure keeping the cause', () {
      final error = _error(status: 500);
      final failure = mapDioError(error);
      expect(failure, isA<UnknownFailure>());
      expect(failure.cause, same(error));
    });

    test('non-Dio error -> UnknownFailure', () {
      expect(mapDioError(StateError('x')), isA<UnknownFailure>());
    });
  });
}
