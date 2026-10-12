import 'package:dio/dio.dart';

import 'data_failure.dart';

/// Translates a Dio error from the Go API into a [DataFailure].
///
/// A 409 is ambiguous on the wire (stale data vs. "card has movements"), so the
/// call site that knows which one it can get passes [conflictIsHasMovements].
/// A 400 or 409 becomes [PeriodClosedFailure] when the server message says the
/// target period is settled or locked; otherwise a 400 is a [ValidationFailure]
/// and a 409 a [ConflictFailure].
DataFailure mapDioError(Object error, {bool conflictIsHasMovements = false}) {
  if (error is! DioException) {
    return UnknownFailure('Ocurrió un error inesperado', cause: error);
  }

  final status = error.response?.statusCode;
  if (status == null) {
    return NetworkFailure('No se pudo conectar con el servidor', cause: error);
  }

  final serverMessage = _serverMessage(error.response?.data);

  switch (status) {
    case 400:
      if (_mentionsClosedPeriod(serverMessage)) {
        return PeriodClosedFailure(
          serverMessage ?? 'El periodo está liquidado y no admite cambios',
          cause: error,
        );
      }
      return ValidationFailure(
        serverMessage ?? 'Los datos enviados no son válidos',
        cause: error,
      );
    case 401:
      return UnauthenticatedFailure(
        serverMessage ?? 'Tu sesión expiró. Inicia sesión de nuevo',
        cause: error,
      );
    case 403:
      return ForbiddenFailure(
        serverMessage ?? 'No tienes permiso para realizar esta acción',
        cause: error,
      );
    case 404:
      return NotFoundFailure(
        serverMessage ?? 'No se encontró el recurso solicitado',
        cause: error,
      );
    case 409:
      if (conflictIsHasMovements) {
        return HasMovementsFailure(
          serverMessage ?? 'No se puede eliminar: tiene movimientos',
          cause: error,
        );
      }
      // Snapshot operations on a settled period answer 409 (transactions use
      // 400), so the message decides before falling back to a plain conflict.
      if (_mentionsClosedPeriod(serverMessage)) {
        return PeriodClosedFailure(serverMessage!, cause: error);
      }
      return ConflictFailure(
        serverMessage ?? 'Los datos cambiaron. Actualiza e intenta de nuevo',
        cause: error,
      );
    default:
      return UnknownFailure(
        serverMessage ?? 'Ocurrió un error inesperado',
        cause: error,
      );
  }
}

/// Go writes `{"error": "..."}` (see handlers/errors.go) or plain text via
/// `http.Error`; anything else yields null so callers use their default.
String? _serverMessage(Object? data) {
  if (data is Map && data['error'] is String) {
    final message = (data['error'] as String).trim();
    return message.isEmpty ? null : message;
  }
  if (data is String) {
    final message = data.trim();
    return message.isEmpty ? null : message;
  }
  return null;
}

bool _mentionsClosedPeriod(String? message) {
  if (message == null) return false;
  final lower = message.toLowerCase();
  return lower.contains('locked period') ||
      lower.contains('settled') ||
      lower.contains('liquidad');
}
