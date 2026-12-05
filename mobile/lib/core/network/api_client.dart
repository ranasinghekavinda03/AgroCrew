import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiClient {
  ApiClient({http.Client? client, this.timeout = const Duration(seconds: 8)})
    : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  Future<Map<String, dynamic>> getJson(Uri uri) async {
    final response = await getJsonResponse(uri, requireSuccess: true);
    return response.body;
  }

  Future<ApiResponse> getJsonResponse(
    Uri uri, {
    Map<String, String>? headers,
    bool requireSuccess = false,
  }) async {
    try {
      final response = await _client
          .get(uri, headers: headers)
          .timeout(timeout);

      if (requireSuccess && response.statusCode != 200) {
        throw ApiException(
          'The backend returned HTTP ${response.statusCode}.',
          kind: ApiErrorKind.http,
          statusCode: response.statusCode,
        );
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException catch (error) {
        throw ApiException(
          'The backend returned invalid JSON.',
          cause: error,
          kind: ApiErrorKind.invalidResponse,
          statusCode: response.statusCode,
        );
      }

      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          'The backend returned an unexpected response.',
          kind: ApiErrorKind.invalidResponse,
          statusCode: response.statusCode,
        );
      }

      return ApiResponse(statusCode: response.statusCode, body: decoded);
    } on TimeoutException catch (error) {
      throw ApiException(
        'The backend request timed out.',
        cause: error,
        kind: ApiErrorKind.timeout,
      );
    } on ApiException {
      rethrow;
    } on Object catch (error) {
      throw ApiException(
        'Unable to connect to the backend.',
        cause: error,
        kind: ApiErrorKind.network,
      );
    }
  }

  Future<ApiDecodedResponse> getDecodedResponse(
    Uri uri, {
    Map<String, String>? headers,
  }) => _decodedRequest(() => _client.get(uri, headers: headers));

  Future<ApiDecodedResponse> postJsonWithHeaders(
    Uri uri,
    Map<String, Object?> body, {
    Map<String, String>? headers,
  }) => _decodedRequest(
    () => _client.post(
      uri,
      headers: {'Content-Type': 'application/json', ...?headers},
      body: jsonEncode(body),
    ),
  );

  Future<ApiDecodedResponse> putJsonWithHeaders(
    Uri uri,
    Map<String, Object?> body, {
    Map<String, String>? headers,
  }) => _decodedRequest(
    () => _client.put(
      uri,
      headers: {'Content-Type': 'application/json', ...?headers},
      body: jsonEncode(body),
    ),
  );

  Future<ApiDecodedResponse> deleteWithHeaders(
    Uri uri, {
    Map<String, String>? headers,
  }) => _decodedRequest(
    () => _client.delete(uri, headers: headers),
    allowEmptyBody: true,
  );

  Future<ApiDecodedResponse> deleteJsonWithHeaders(
    Uri uri,
    Map<String, Object?> body, {
    Map<String, String>? headers,
  }) => _decodedRequest(
    () => _client.delete(
      uri,
      headers: {'Content-Type': 'application/json', ...?headers},
      body: jsonEncode(body),
    ),
  );

  Future<ApiDecodedResponse> _decodedRequest(
    Future<http.Response> Function() send, {
    bool allowEmptyBody = false,
  }) async {
    try {
      final response = await send().timeout(timeout);
      if (allowEmptyBody && response.body.trim().isEmpty) {
        return ApiDecodedResponse(statusCode: response.statusCode, body: null);
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException catch (error) {
        throw ApiException(
          'The backend returned invalid JSON.',
          cause: error,
          kind: ApiErrorKind.invalidResponse,
          statusCode: response.statusCode,
        );
      }
      return ApiDecodedResponse(statusCode: response.statusCode, body: decoded);
    } on TimeoutException catch (error) {
      throw ApiException(
        'The backend request timed out.',
        cause: error,
        kind: ApiErrorKind.timeout,
      );
    } on ApiException {
      rethrow;
    } on Object catch (error) {
      throw ApiException(
        'Unable to connect to the backend.',
        cause: error,
        kind: ApiErrorKind.network,
      );
    }
  }

  Future<ApiResponse> postJson(Uri uri, Map<String, Object?> body) async {
    return _postJson(uri, body, allowEmptyBody: false);
  }

  /// Posts JSON while allowing a successful endpoint, such as logout, to
  /// return an empty response body.
  Future<ApiResponse> postJsonAllowEmpty(
    Uri uri,
    Map<String, Object?> body,
  ) async {
    return _postJson(uri, body, allowEmptyBody: true);
  }

  Future<ApiResponse> _postJson(
    Uri uri,
    Map<String, Object?> body, {
    required bool allowEmptyBody,
  }) async {
    try {
      final response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(timeout);

      if (allowEmptyBody && response.body.trim().isEmpty) {
        return ApiResponse(statusCode: response.statusCode, body: const {});
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException catch (error) {
        throw ApiException(
          'The backend returned invalid JSON.',
          cause: error,
          kind: ApiErrorKind.invalidResponse,
          statusCode: response.statusCode,
        );
      }

      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          'The backend returned an unexpected response.',
          kind: ApiErrorKind.invalidResponse,
          statusCode: response.statusCode,
        );
      }

      return ApiResponse(statusCode: response.statusCode, body: decoded);
    } on TimeoutException catch (error) {
      throw ApiException(
        'The backend request timed out.',
        cause: error,
        kind: ApiErrorKind.timeout,
      );
    } on ApiException {
      rethrow;
    } on Object catch (error) {
      throw ApiException(
        'Unable to connect to the backend.',
        cause: error,
        kind: ApiErrorKind.network,
      );
    }
  }

  void close() => _client.close();
}

class ApiResponse {
  const ApiResponse({required this.statusCode, required this.body});

  final int statusCode;
  final Map<String, dynamic> body;
}

class ApiDecodedResponse {
  const ApiDecodedResponse({required this.statusCode, required this.body});

  final int statusCode;
  final Object? body;
}

enum ApiErrorKind { http, network, timeout, invalidResponse }

class ApiException implements Exception {
  const ApiException(
    this.message, {
    this.cause,
    this.kind = ApiErrorKind.invalidResponse,
    this.statusCode,
  });

  final String message;
  final Object? cause;
  final ApiErrorKind kind;
  final int? statusCode;

  @override
  String toString() => message;
}
