import 'dart:convert';

import '../../../core/config/api_config.dart';
import '../../../core/network/api_client.dart';
import '../../auth/data/auth_service.dart';
import '../../auth/data/auth_session.dart';
import 'models/crop_observation_correction.dart';

class CropObservationCorrectionService {
  CropObservationCorrectionService({
    required this.apiClient,
    required this.session,
    required this.authService,
  });

  final ApiClient apiClient;
  final AuthSession session;
  final AuthService authService;

  Future<CropObservationCorrection> createCorrection(
    CropObservationCorrectionIntent intent,
  ) async {
    final payload = _payload(intent);
    final access = await _access();
    _ensureCurrent(access.generation);
    try {
      final response = await apiClient.postJsonWithHeaders(
        _endpoint(intent.cropCycleId, intent.observationId),
        payload,
        headers: {
          ..._authorization(access.accessToken),
          'Idempotency-Key': intent.idempotencyKey,
        },
      );
      _ensureCurrent(access.generation);
      if (response.statusCode != 201) {
        if (_isDefiniteRejection(response.statusCode)) {
          throw _createStatus(response.statusCode);
        }
        throw _ambiguous(intent);
      }
      try {
        final correction = CropObservationCorrection.fromJson(response.body);
        final request = intent.request;
        if (correction.observationId != intent.observationId ||
            correction.supersedesCorrectionId !=
                request.supersedesCorrectionId ||
            correction.observationDate != request.observationDate ||
            correction.category != request.category ||
            correction.notes != request.notes ||
            correction.reason != request.reason) {
          throw const FormatException();
        }
        return correction;
      } on FormatException {
        throw _ambiguous(intent);
      }
    } on ApiException catch (error) {
      _ensureCurrent(access.generation);
      final status = error.statusCode;
      if (status != null && _isDefiniteRejection(status)) {
        throw _createStatus(status);
      }
      throw _ambiguous(intent);
    }
  }

  Future<CropObservationCorrectionHistory> getCorrectionHistory(
    int cropCycleId,
    int observationId, {
    int limit = 100,
    int offset = 0,
  }) async {
    _validateTarget(cropCycleId, observationId);
    if (limit < 1 || limit > 100 || offset < 0) {
      throw const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.validation,
        'The correction page request is invalid.',
      );
    }
    final uri = _endpoint(
      cropCycleId,
      observationId,
    ).replace(queryParameters: {'limit': '$limit', 'offset': '$offset'});
    final response = await _authenticatedGet(uri);
    if (response.statusCode != 200) throw _readStatus(response.statusCode);
    try {
      return CropObservationCorrectionHistory.fromJson(
        response.body,
        expectedCropCycleId: cropCycleId,
        expectedObservationId: observationId,
        expectedLimit: limit,
        expectedOffset: offset,
      );
    } on FormatException {
      throw _invalidResponse();
    }
  }

  Map<String, Object?> _payload(CropObservationCorrectionIntent intent) {
    try {
      _validateTarget(intent.cropCycleId, intent.observationId);
      final payload = intent.request.toJson();
      if (!_validUuid(intent.idempotencyKey)) throw const FormatException();
      jsonEncode(payload);
      return payload;
    } on CropObservationCorrectionException {
      rethrow;
    } on Object {
      throw const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.validation,
        'The correction information is invalid.',
      );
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
      throw const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.unauthorized,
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
      throw const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.unauthorized,
        'Your session has expired. Please log in again.',
      );
    }
  }

  void _ensureCurrent(int generation) {
    if (!session.isCurrentGeneration(generation)) throw _stale();
  }

  static void _validateTarget(int cropCycleId, int observationId) {
    if (cropCycleId <= 0 || observationId <= 0) {
      throw const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.validation,
        'The correction target is invalid.',
      );
    }
  }

  static bool _isDefiniteRejection(int status) =>
      status == 401 || status == 404 || status == 409 || status == 422;

  static CropObservationCorrectionException _createStatus(int status) =>
      switch (status) {
        401 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.unauthorized,
          'Your session has expired. Please log in again.',
        ),
        404 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.notFound,
          'Crop cycle, observation, or correction predecessor not found.',
        ),
        409 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.conflict,
          'The correction conflicts with the current history state.',
        ),
        422 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.validation,
          'Please review the correction information and try again.',
        ),
        _ => throw StateError('Not a definite correction rejection.'),
      };

  static CropObservationCorrectionException _readStatus(int status) =>
      switch (status) {
        401 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.unauthorized,
          'Your session has expired. Please log in again.',
        ),
        404 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.notFound,
          'Crop cycle or observation not found.',
        ),
        422 => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.validation,
          'The correction history request is invalid.',
        ),
        >= 200 && < 300 => _invalidResponse(),
        _ => const CropObservationCorrectionException(
          CropObservationCorrectionFailureType.server,
          'Unable to load correction history. Please try again.',
        ),
      };

  static CropObservationCorrectionException _transport(
    ApiException error,
  ) => switch (error.kind) {
    ApiErrorKind.network => const CropObservationCorrectionException(
      CropObservationCorrectionFailureType.network,
      'Unable to load correction history. Check your connection and try again.',
    ),
    ApiErrorKind.timeout => const CropObservationCorrectionException(
      CropObservationCorrectionFailureType.timeout,
      'The correction history request took too long. Please try again.',
    ),
    ApiErrorKind.http || ApiErrorKind.invalidResponse => _invalidResponse(),
  };

  static CropObservationCorrectionException _refreshFailure(
    RefreshException error,
  ) => switch (error.type) {
    RefreshFailureType.network => const CropObservationCorrectionException(
      CropObservationCorrectionFailureType.network,
      'Unable to refresh your session. Check your connection and try again.',
    ),
    RefreshFailureType.timeout => const CropObservationCorrectionException(
      CropObservationCorrectionFailureType.timeout,
      'The session refresh took too long. Please try again.',
    ),
    RefreshFailureType.server || RefreshFailureType.invalidResponse =>
      const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.server,
        'AgroCrew could not refresh your session. Please try again.',
      ),
    RefreshFailureType.unauthorized ||
    RefreshFailureType.validation => const CropObservationCorrectionException(
      CropObservationCorrectionFailureType.unauthorized,
      'Your session has expired. Please log in again.',
    ),
  };

  static CropObservationCorrectionException _ambiguous(
    CropObservationCorrectionIntent intent,
  ) => CropObservationCorrectionException(
    CropObservationCorrectionFailureType.ambiguousCreation,
    'The correction may have been saved. Review the correction history before trying again.',
    intent: intent,
  );

  static CropObservationCorrectionException _invalidResponse() =>
      const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.invalidResponse,
        'AgroCrew returned invalid correction information.',
      );

  static CropObservationCorrectionException _stale() =>
      const CropObservationCorrectionException(
        CropObservationCorrectionFailureType.staleSession,
        'This correction response belongs to an earlier session.',
      );

  static Uri _endpoint(int cropCycleId, int observationId) =>
      ApiConfig.endpoint(
        '/api/v1/crops/$cropCycleId/observations/$observationId/corrections',
      );

  static Map<String, String> _authorization(String token) => {
    'Authorization': 'Bearer $token',
  };

  static bool _validUuid(String value) => RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  ).hasMatch(value);
}

enum CropObservationCorrectionFailureType {
  unauthorized,
  notFound,
  conflict,
  validation,
  server,
  network,
  timeout,
  invalidResponse,
  staleSession,
  ambiguousCreation,
}

class CropObservationCorrectionException implements Exception {
  const CropObservationCorrectionException(
    this.type,
    this.message, {
    this.intent,
  });

  final CropObservationCorrectionFailureType type;
  final String message;
  final CropObservationCorrectionIntent? intent;

  @override
  String toString() => message;
}
