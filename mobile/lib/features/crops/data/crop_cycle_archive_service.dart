import 'dart:convert';

import '../../../core/config/api_config.dart';
import '../../../core/network/api_client.dart';
import '../../auth/data/auth_service.dart';
import '../../auth/data/auth_session.dart';
import 'models/crop_cycle_archive.dart';

class CropCycleArchiveService {
  CropCycleArchiveService({
    required this.apiClient,
    required this.session,
    required this.authService,
  });

  final ApiClient apiClient;
  final AuthSession session;
  final AuthService authService;

  Future<CropCycleArchiveSnapshot> archiveCropCycle(
    CropCycleArchiveIntent intent,
  ) => _mutate(intent, CropCycleArchiveAction.archive);

  Future<CropCycleArchiveSnapshot> restoreCropCycle(
    CropCycleArchiveIntent intent,
  ) => _mutate(intent, CropCycleArchiveAction.restore);

  Future<CropCycleArchiveSnapshot> getLifecycleSnapshot(int cropCycleId) async {
    _validateId(cropCycleId);
    final response = await _authenticatedGet(
      ApiConfig.endpoint('/api/v1/crops/$cropCycleId'),
    );
    if (response.statusCode != 200) throw _readStatus(response.statusCode);
    final snapshot = _parse(response.body);
    if (snapshot.cropCycleId != cropCycleId) throw _invalidResponse();
    return snapshot;
  }

  Future<List<CropCycleArchiveSnapshot>> listByArchiveState({
    required bool archived,
    int? farmId,
    int limit = 100,
    int offset = 0,
  }) async {
    if (limit < 1 ||
        limit > 100 ||
        offset < 0 ||
        (farmId != null && farmId <= 0)) {
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.validation,
        'The CropCycle archive page request is invalid.',
      );
    }
    final uri = ApiConfig.endpoint('/api/v1/crops').replace(
      queryParameters: {
        'archived': '$archived',
        'limit': '$limit',
        'offset': '$offset',
        if (farmId != null) 'farm_id': '$farmId',
      },
    );
    final response = await _authenticatedGet(uri);
    if (response.statusCode != 200) throw _readStatus(response.statusCode);
    try {
      final body = response.body;
      if (body is! List || body.length > limit) throw const FormatException();
      final snapshots = body
          .map(CropCycleArchiveSnapshot.fromJson)
          .toList(growable: false);
      if (snapshots.map((item) => item.cropCycleId).toSet().length !=
              snapshots.length ||
          snapshots.any((item) => item.isArchived != archived) ||
          (farmId != null &&
              snapshots.any((item) => item.cropCycle.farmId != farmId))) {
        throw const FormatException();
      }
      return List<CropCycleArchiveSnapshot>.unmodifiable(snapshots);
    } on FormatException {
      throw _invalidResponse();
    }
  }

  Future<CropCycleArchiveSnapshot> _mutate(
    CropCycleArchiveIntent intent,
    CropCycleArchiveAction requiredAction,
  ) async {
    if (intent.action != requiredAction ||
        intent.cropCycleId <= 0 ||
        intent.expectedVersion <= 0) {
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.validation,
        'The CropCycle archive request is invalid.',
      );
    }
    final payload = <String, Object?>{
      'expected_version': intent.expectedVersion,
    };
    try {
      jsonEncode(payload);
    } on Object {
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.validation,
        'The CropCycle archive request is invalid.',
      );
    }
    final access = await _access();
    _ensureCurrent(access.generation);
    try {
      final uri = ApiConfig.endpoint(
        '/api/v1/crops/${intent.cropCycleId}/archive',
      );
      final headers = _authorization(access.accessToken);
      final response = requiredAction == CropCycleArchiveAction.archive
          ? await apiClient.putJsonWithHeaders(uri, payload, headers: headers)
          : await apiClient.deleteJsonWithHeaders(
              uri,
              payload,
              headers: headers,
            );
      _ensureCurrent(access.generation);
      if (response.statusCode != 200) {
        if (_isDefiniteRejection(response.statusCode)) {
          throw _mutationStatus(response.statusCode);
        }
        throw _ambiguous(intent);
      }
      try {
        final snapshot = CropCycleArchiveSnapshot.fromJson(response.body);
        if (snapshot.cropCycleId != intent.cropCycleId ||
            snapshot.isArchived != intent.requestedArchivedState ||
            snapshot.version != intent.expectedResponseVersion) {
          throw const FormatException();
        }
        return snapshot;
      } on FormatException {
        throw _ambiguous(intent);
      }
    } on ApiException catch (error) {
      _ensureCurrent(access.generation);
      final status = error.statusCode;
      if (status != null && _isDefiniteRejection(status)) {
        throw _mutationStatus(status);
      }
      throw _ambiguous(intent);
    }
  }

  Future<ApiDecodedResponse> _authenticatedGet(Uri uri) async {
    var access = await _access();
    _ensureCurrent(access.generation);
    try {
      var response = await _get(uri, access.accessToken);
      _ensureCurrent(access.generation);
      if (response.statusCode == 401) {
        access = await _refresh(access.generation);
        _ensureCurrent(access.generation);
        response = await _get(uri, access.accessToken);
        _ensureCurrent(access.generation);
      }
      return response;
    } on ApiException catch (error) {
      _ensureCurrent(access.generation);
      throw _transport(error);
    }
  }

  Future<ApiDecodedResponse> _get(Uri uri, String token) async {
    try {
      return await apiClient.getDecodedResponse(
        uri,
        headers: _authorization(token),
      );
    } on ApiException catch (error) {
      if (error.statusCode != null) {
        return ApiDecodedResponse(statusCode: error.statusCode!, body: null);
      }
      rethrow;
    }
  }

  Future<AuthenticatedAccess> _access() async {
    final generation = session.generation;
    final beganAuthenticated = session.isCurrentGeneration(generation);
    try {
      return await session.authenticatedAccess(authService);
    } on RefreshException catch (error) {
      if (beganAuthenticated && !session.isCurrentGeneration(generation)) {
        throw _stale();
      }
      throw _refreshFailure(error);
    } on Object {
      if (beganAuthenticated && !session.isCurrentGeneration(generation)) {
        throw _stale();
      }
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.authenticationUnavailable,
        'Your session has expired. Please log in again.',
      );
    }
  }

  Future<AuthenticatedAccess> _refresh(int generation) async {
    try {
      return await session.refreshAuthenticatedAccess(authService, generation);
    } on RefreshException catch (error) {
      if (!session.isCurrentGeneration(generation)) throw _stale();
      throw _refreshFailure(error);
    } on Object {
      if (!session.isCurrentGeneration(generation)) throw _stale();
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.unauthorized,
        'Your session has expired. Please log in again.',
      );
    }
  }

  void _ensureCurrent(int generation) {
    if (!session.isCurrentGeneration(generation)) throw _stale();
  }

  static void _validateId(int id) {
    if (id <= 0) {
      throw const CropCycleArchiveException(
        CropCycleArchiveFailureType.validation,
        'The CropCycle ID is invalid.',
      );
    }
  }

  static CropCycleArchiveSnapshot _parse(Object? body) {
    try {
      return CropCycleArchiveSnapshot.fromJson(body);
    } on FormatException {
      throw _invalidResponse();
    }
  }

  static bool _isDefiniteRejection(int status) =>
      status == 401 || status == 404 || status == 409 || status == 422;

  static CropCycleArchiveException _mutationStatus(int status) =>
      switch (status) {
        401 => const CropCycleArchiveException(
          CropCycleArchiveFailureType.unauthorized,
          'Your session has expired. Please log in again.',
        ),
        404 => const CropCycleArchiveException(
          CropCycleArchiveFailureType.notFound,
          'CropCycle not found.',
        ),
        409 => const CropCycleArchiveException(
          CropCycleArchiveFailureType.conflict,
          'The CropCycle archive request conflicts with its current version.',
        ),
        422 => const CropCycleArchiveException(
          CropCycleArchiveFailureType.validation,
          'Please review the CropCycle archive request and try again.',
        ),
        _ => throw StateError('Not a definite lifecycle rejection.'),
      };

  static CropCycleArchiveException _readStatus(int status) => switch (status) {
    401 => const CropCycleArchiveException(
      CropCycleArchiveFailureType.unauthorized,
      'Your session has expired. Please log in again.',
    ),
    404 => const CropCycleArchiveException(
      CropCycleArchiveFailureType.notFound,
      'CropCycle not found.',
    ),
    422 => const CropCycleArchiveException(
      CropCycleArchiveFailureType.validation,
      'The CropCycle request is invalid.',
    ),
    _ => const CropCycleArchiveException(
      CropCycleArchiveFailureType.server,
      'AgroCrew could not load CropCycle archive information.',
    ),
  };

  static CropCycleArchiveException _transport(ApiException error) =>
      switch (error.kind) {
        ApiErrorKind.network => const CropCycleArchiveException(
          CropCycleArchiveFailureType.network,
          'Unable to load CropCycle archive information. Check your connection and try again.',
        ),
        ApiErrorKind.timeout => const CropCycleArchiveException(
          CropCycleArchiveFailureType.timeout,
          'The CropCycle archive request took too long. Please try again.',
        ),
        ApiErrorKind.http || ApiErrorKind.invalidResponse => _invalidResponse(),
      };

  static CropCycleArchiveException _refreshFailure(
    RefreshException error,
  ) => switch (error.type) {
    RefreshFailureType.network => const CropCycleArchiveException(
      CropCycleArchiveFailureType.network,
      'Unable to refresh your session. Check your connection and try again.',
    ),
    RefreshFailureType.timeout => const CropCycleArchiveException(
      CropCycleArchiveFailureType.timeout,
      'The session refresh took too long. Please try again.',
    ),
    RefreshFailureType.server ||
    RefreshFailureType.invalidResponse => const CropCycleArchiveException(
      CropCycleArchiveFailureType.server,
      'AgroCrew could not refresh your session. Please try again.',
    ),
    RefreshFailureType.unauthorized ||
    RefreshFailureType.validation => const CropCycleArchiveException(
      CropCycleArchiveFailureType.unauthorized,
      'Your session has expired. Please log in again.',
    ),
  };

  static CropCycleArchiveException _ambiguous(CropCycleArchiveIntent intent) =>
      CropCycleArchiveException(
        CropCycleArchiveFailureType.ambiguousMutation,
        'The CropCycle archive state may have changed. Refresh its details before trying again.',
        intent: intent,
      );

  static CropCycleArchiveException _invalidResponse() =>
      const CropCycleArchiveException(
        CropCycleArchiveFailureType.invalidResponse,
        'AgroCrew returned invalid CropCycle archive information.',
      );

  static CropCycleArchiveException _stale() => const CropCycleArchiveException(
    CropCycleArchiveFailureType.staleSession,
    'This CropCycle archive response belongs to an earlier session.',
  );

  static Map<String, String> _authorization(String token) => {
    'Authorization': 'Bearer $token',
  };
}

enum CropCycleArchiveFailureType {
  validation,
  authenticationUnavailable,
  unauthorized,
  notFound,
  conflict,
  network,
  timeout,
  server,
  invalidResponse,
  staleSession,
  ambiguousMutation,
}

class CropCycleArchiveException implements Exception {
  const CropCycleArchiveException(this.type, this.message, {this.intent});

  final CropCycleArchiveFailureType type;
  final String message;
  final CropCycleArchiveIntent? intent;

  @override
  String toString() => message;
}
