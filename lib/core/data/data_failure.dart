/// Transport-agnostic error vocabulary for repositories.
///
/// Both the Dio (Go API) and Supabase implementations translate their native
/// errors into one of these subtypes, so the UI can `switch` exhaustively
/// without knowing HTTP status codes or SQLSTATE values.
sealed class DataFailure implements Exception {
  const DataFailure(this.message, {this.cause});

  /// User-facing message (Spanish).
  final String message;

  /// Original error that triggered this failure, kept for diagnostics.
  final Object? cause;

  @override
  String toString() => message;
}

/// The session is missing or expired (HTTP 401, FZ401, PGRST301).
final class UnauthenticatedFailure extends DataFailure {
  const UnauthenticatedFailure(super.message, {super.cause});
}

/// The caller is authenticated but not allowed to do this (403, FZ403, 42501).
final class ForbiddenFailure extends DataFailure {
  const ForbiddenFailure(super.message, {super.cause});
}

/// The requested resource does not exist (404, FZ404, PGRST116).
final class NotFoundFailure extends DataFailure {
  const NotFoundFailure(super.message, {super.cause});
}

/// The input was rejected (400, FZ400, constraint violations).
final class ValidationFailure extends DataFailure {
  const ValidationFailure(super.message, {super.cause});
}

/// The change collides with the current state (stale order, unique violation).
final class ConflictFailure extends DataFailure {
  const ConflictFailure(super.message, {super.cause});
}

/// The target period is settled or locked and accepts no changes (FZ423).
final class PeriodClosedFailure extends DataFailure {
  const PeriodClosedFailure(super.message, {super.cause});
}

/// A vault card cannot be deleted because it already has movements (FZ412).
final class HasMovementsFailure extends DataFailure {
  const HasMovementsFailure(super.message, {super.cause});
}

/// The server could not be reached (no response, socket error, timeout).
final class NetworkFailure extends DataFailure {
  const NetworkFailure(super.message, {super.cause});
}

/// Anything that does not map to a more specific failure.
final class UnknownFailure extends DataFailure {
  const UnknownFailure(super.message, {super.cause});
}
