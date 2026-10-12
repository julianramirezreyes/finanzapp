import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'data_failure.dart';

/// Translates an error from a Supabase call (PostgREST, RPC or auth) into a
/// [DataFailure].
///
/// Custom `FZ*` SQLSTATEs are raised by our own functions with a Spanish,
/// user-facing message, so that message is kept. For standard Postgres/PostgREST
/// codes the raw message can leak table and constraint names, so a fixed
/// Spanish message is used instead and the original error stays in `cause`.
DataFailure mapPostgrestError(Object error) {
  if (error is PostgrestException) return _fromPostgrest(error);

  if (error is AuthRetryableFetchException) {
    return NetworkFailure(_networkMessage, cause: error);
  }
  if (error is AuthException) {
    return UnauthenticatedFailure(
      'Tu sesión expiró. Inicia sesión de nuevo',
      cause: error,
    );
  }
  if (error is SocketException ||
      error is TimeoutException ||
      // package:http's ClientException is not re-exported by supabase_flutter
      // and http is only a transitive dependency, so match it by name.
      error.runtimeType.toString() == 'ClientException') {
    return NetworkFailure(_networkMessage, cause: error);
  }
  return UnknownFailure(_unknownMessage, cause: error);
}

const _networkMessage = 'No se pudo conectar con el servidor';
const _unknownMessage = 'Ocurrió un error inesperado';

DataFailure _fromPostgrest(PostgrestException e) {
  final sqlMessage = e.message.trim();
  switch (e.code) {
    case 'FZ400':
      return ValidationFailure(
        sqlMessage.isEmpty ? 'Los datos enviados no son válidos' : sqlMessage,
        cause: e,
      );
    case 'FZ401':
      return UnauthenticatedFailure(
        sqlMessage.isEmpty ? 'Tu sesión expiró' : sqlMessage,
        cause: e,
      );
    case 'FZ403':
      return ForbiddenFailure(
        sqlMessage.isEmpty
            ? 'No tienes permiso para realizar esta acción'
            : sqlMessage,
        cause: e,
      );
    case 'FZ404':
      return NotFoundFailure(
        sqlMessage.isEmpty
            ? 'No se encontró el recurso solicitado'
            : sqlMessage,
        cause: e,
      );
    case 'FZ409':
      return ConflictFailure(
        sqlMessage.isEmpty
            ? 'Los datos cambiaron. Actualiza e intenta de nuevo'
            : sqlMessage,
        cause: e,
      );
    case 'FZ412':
      return HasMovementsFailure(
        sqlMessage.isEmpty
            ? 'No se puede eliminar: tiene movimientos'
            : sqlMessage,
        cause: e,
      );
    case 'FZ423':
      return PeriodClosedFailure(
        sqlMessage.isEmpty
            ? 'El periodo está liquidado y no admite cambios'
            : sqlMessage,
        cause: e,
      );
    case 'PGRST301':
      return UnauthenticatedFailure(
        'Tu sesión expiró. Inicia sesión de nuevo',
        cause: e,
      );
    case 'PGRST116':
      return NotFoundFailure('No se encontró el recurso solicitado', cause: e);
    case '42501':
      return ForbiddenFailure(
        'No tienes permiso para realizar esta acción',
        cause: e,
      );
    case '23514':
    case '23503':
    case '23502':
    case '22P02':
      return ValidationFailure('Los datos enviados no son válidos', cause: e);
    case '23505':
      return ConflictFailure(
        'El recurso ya existe o entra en conflicto con uno existente',
        cause: e,
      );
    default:
      return UnknownFailure(_unknownMessage, cause: e);
  }
}
