import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A captured outgoing PostgREST/RPC request, exposed to tests for assertions.
class CapturedSupabaseRequest {
  CapturedSupabaseRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
  });

  final String method;

  /// Full request URI, including query parameters.
  final Uri uri;
  final Map<String, String> headers;

  /// Decoded JSON body, or `null` when the request had no body.
  final dynamic body;

  String get path => uri.path;

  Map<String, String> get query => uri.queryParameters;

  /// Convenience accessor for JSON object bodies.
  Map<String, dynamic> get json => body as Map<String, dynamic>;
}

/// A canned reply for [FakeSupabaseHttp]: an HTTP response or a transport
/// failure.
class FakeResponse {
  FakeResponse._(this.statusCode, this.body, this.failure);

  /// A response carrying a JSON [body] (object or array).
  factory FakeResponse.json(Object? body, {int statusCode = 200}) =>
      FakeResponse._(statusCode, jsonEncode(body), null);

  /// A PostgREST error body, e.g. `{"code":"FZ409","message":"..."}`.
  factory FakeResponse.error(
    int statusCode, {
    required String code,
    String message = '',
    String? details,
    String? hint,
  }) => FakeResponse._(
    statusCode,
    jsonEncode({
      'code': code,
      'message': message,
      'details': details,
      'hint': hint,
    }),
    null,
  );

  /// A failure raised by the transport itself (offline, timeout, ...).
  factory FakeResponse.transportError(Object error) =>
      FakeResponse._(0, '', error);

  final int statusCode;
  final String body;
  final Object? failure;
}

/// A [SupabaseClient] backed by an in-memory `package:http` [MockClient].
///
/// Records every outgoing request so tests can assert the exact method, path,
/// query and payload a repository sends, and replays queued [FakeResponse]s.
/// When the queue holds more than one reply they are consumed in order and the
/// last one repeats; with an empty queue a request throws [StateError].
class FakeSupabaseHttp {
  FakeSupabaseHttp() {
    _mock = MockClient(_handle);
    client = SupabaseClient(
      'https://test.supabase.local',
      'test-anon-key',
      httpClient: _mock,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
  }

  late final MockClient _mock;

  /// The client to hand to the repository under test.
  late final SupabaseClient client;

  /// All requests that passed through the transport, in order.
  final List<CapturedSupabaseRequest> requests = <CapturedSupabaseRequest>[];

  final List<FakeResponse> _queue = <FakeResponse>[];
  int _served = 0;

  CapturedSupabaseRequest get lastRequest => requests.last;

  /// Installs a signed-in session for [userId] without touching the network.
  ///
  /// The session has no refresh token, so a refresh attempt fails like a dead
  /// session would. Requests then carry `Authorization: Bearer
  /// fake-access-token`.
  Future<void> signInAs(String userId, {String email = 'user@test.dev'}) async {
    final expiresAt =
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000;
    await client.auth.recoverSession(
      jsonEncode({
        'access_token': 'fake-access-token',
        'token_type': 'bearer',
        'expires_in': 3600,
        'expires_at': expiresAt,
        'user': {
          'id': userId,
          'aud': 'authenticated',
          'email': email,
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
  }

  void enqueue(FakeResponse response) => _queue.add(response);

  Future<http.Response> _handle(http.Request request) async {
    final raw = request.body;
    requests.add(
      CapturedSupabaseRequest(
        method: request.method,
        uri: request.url,
        headers: Map<String, String>.from(request.headers),
        body: raw.isEmpty ? null : jsonDecode(raw),
      ),
    );

    if (_queue.isEmpty) {
      throw StateError(
        'FakeSupabaseHttp: no response queued for '
        '${request.method} ${request.url.path}',
      );
    }
    final index = _served < _queue.length ? _served : _queue.length - 1;
    _served++;
    final reply = _queue[index];
    final failure = reply.failure;
    if (failure != null) throw failure;

    return http.Response(
      reply.body,
      reply.statusCode,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}
