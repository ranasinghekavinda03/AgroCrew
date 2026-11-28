import 'dart:convert';

import '../../../core/config/api_config.dart';
import '../../../core/network/api_client.dart';
import '../../auth/data/auth_service.dart';
import '../../auth/data/auth_session.dart';
import 'models/crop_observation.dart';

class CropObservationService {
  CropObservationService({
    required this.apiClient,
    required this.session,
    required this.authService,
  });

  final ApiClient apiClient;
  final AuthSession session;
  final AuthService authService;

  Future<CropObservation> createObservation(
    int cropCycleId,
    CropObservationCreate request,
  ) async {
    _validateCropCycleId(cropCycleId);
    final payload = _serializePayload(request);
    final access = await _access();
    _ensureCurrent(access.generation);
    try {
      final response = await apiClient.postJsonWithHeaders(
        ApiConfig.endpoint('/api/v1/crops/$cropCycleId/observations'),
        payload,
        headers: _authorization(access.accessToken),
      );
      _ensureCurrent(access.generation);
      if (response.statusCode != 201) {
        if (_isDefiniteCreateRejection(response.statusCode)) {
          throw _createStatusException(response.statusCode);
        }
        throw _ambiguousCreation();
      }
      try {
        final observation = CropObservation.fromJson(response.body);
        if (observation.cropCycleId != cropCycleId) {
          throw const FormatException();
        }
        return observation;
      } on FormatException {
        throw _ambiguousCreation();
      }
    } on ApiException catch (error) {
      _ensureCurrent(access.generation);
      final status = error.statusCode;
      if (status != null && _isDefiniteCreateRejection(status)) {
        throw _createStatusException(status);
      }
      throw _ambiguousCreation();
    }
  }

  Future<List<CropObservation>> listObservations(
    int cropCycleId, {
    int limit = 100,
    int offset = 0,
  }) async {
    _validateCropCycleId(cropCycleId);
    if (limit < 1 || limit > 100 || offset < 0) {
      throw const CropObservationException(
        CropObservationFailureType.validation,
        'The observation page request is invalid.',
      );
    }
    final uri = ApiConfig.endpoint('/api/v1/crops/$cropCycleId/observations')
        .replace(queryParameters: {'limit': '$limit', 'offset': '$offset'});
    final response = await _authenticatedGet(uri);
    if (response.statusCode != 200) {
      throw _readStatusException(response.statusCode, parentLookup: true);
    }
    try {
      final body = response.body;
      if (body is! List) throw const FormatException();
      final observations = body
          .map(CropObservation.fromJson)
          .toList(growable: false);
      if (observations.length > limit ||
          observations.any((item) => item.cropCycleId != cropCycleId)) {
        throw const FormatException();
      }
      // Preserve the authoritative backend page, including duplicate IDs that
      // may occur across offset pages during concurrent inserts. A future
      // timeline presentation layer owns cross-page deduplication.
      return List<CropObservation>.unmodifiable(observations);
    } on FormatException {
      throw _invalidResponse();
    }
  }

  Future<CropObservation> getObservation(
    int cropCycleId,
    int observationId,
  ) async {
    _validateCropCycleId(cropCycleId);
    _validateObservationId(observationId);
    final response = await _authenticatedGet(
      ApiConfig.endpoint(
        '/api/v1/crops/$cropCycleId/observations/$observationId',
      ),
    );
    if (response.statusCode != 200) {
      throw _readStatusException(response.statusCode, parentLookup: false);
    }
    final observation = _parseObservation(response.body);
    if (observation.id != observationId ||
        observation.cropCycleId != cropCycleId) {
      throw _invalidResponse();
    }
    return observation;
  }

  Future<ApiDecodedResponse> _authenticatedGet(Uri uri) async {
    var access = await _access();
    _ensureCurrent(access.generation);
    try {
      var response = await _getPreservingStatus(uri, access.accessToken);
      _ensureCurrent(access.generation);
      if (response.statusCode == 401) {
        access = await _refresh(access.generation);
        _ensureCurrent(access.generation);
        response = await _getPreservingStatus(uri, access.accessToken);
        _ensureCurrent(access.generation);
      }
      return response;
    } on ApiException catch (error) {
      _ensureCurrent(access.generation);
      throw _transportException(error);
    }
  }

  Future<ApiDecodedResponse> _getPreservingStatus(Uri uri, String token) async {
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
        throw _staleSession();
      }
      throw _refreshException(error);
    } on Object {
      if (beganAuthenticated && !session.isCurrentGeneration(generation)) {
        throw _staleSession();
      }
      throw const CropObservationException(
        CropObservationFailureType.unauthorized,
        'Your session has expired. Please log in again.',
      );
    }
  }

  Future<AuthenticatedAccess> _refresh(int generation) async {
    try {
      return await session.refreshAuthenticatedAccess(authService, generation);
    } on RefreshException catch (error) {
      if (!session.isCurrentGeneration(generation)) throw _staleSession();
      throw _refreshException(error);
    } on Object {
      if (!session.isCurrentGeneration(generation)) throw _staleSession();
      throw const CropObservationException(
        CropObservationFailureType.unauthorized,
        'Your session has expired. Please log in again.',
      );
    }
  }

  void _ensureCurrent(int generation) {
    if (!session.isCurrentGeneration(generation)) throw _staleSession();
  }

  void _validateCropCycleId(int id) {
    if (id <= 0) {
      throw const CropObservationException(
        CropObservationFailureType.validation,
        'The crop cycle ID is invalid.',
      );
    }
  }

  void _validateObservationId(int id) {
    if (id <= 0) {
      throw const CropObservationException(
        CropObservationFailureType.validation,
        'The observation ID is invalid.',
      );
    }
  }

  Map<String, Object?> _serializePayload(CropObservationCreate request) {
    try {
      final payload = request.toJson();
      jsonEncode(payload);
      return payload;
    } on Object {
      throw const CropObservationException(
        CropObservationFailureType.validation,
        'The observation information is invalid.',
      );
    }
  }

  CropObservation _parseObservation(Object? body) {
    try {
      return CropObservation.fromJson(body);
    } on FormatException {
      throw _invalidResponse();
    }
  }

  CropObservationException _transportException(ApiException error) =>
      switch (error.kind) {
        ApiErrorKind.network => const CropObservationException(
          CropObservationFailureType.network,
          'Unable to load observations. Check your connection and try again.',
        ),
        ApiErrorKind.timeout => const CropObservationException(
          CropObservationFailureType.timeout,
          'The observation request took too long. Please try again.',
        ),
        ApiErrorKind.http || ApiErrorKind.invalidResponse => _invalidResponse(),
      };

  CropObservationException _refreshException(
    RefreshException error,
  ) => switch (error.type) {
    RefreshFailureType.network => const CropObservationException(
      CropObservationFailureType.network,
      'Unable to refresh your session. Check your connection and try again.',
    ),
    RefreshFailureType.timeout => const CropObservationException(
      CropObservationFailureType.timeout,
      'The session refresh took too long. Please try again.',
    ),
    RefreshFailureType.server ||
    RefreshFailureType.invalidResponse => const CropObservationException(
      CropObservationFailureType.server,
      'AgroCrew could not refresh your session. Please try again.',
    ),
    RefreshFailureType.unauthorized ||
    RefreshFailureType.validation => const CropObservationException(
      CropObservationFailureType.unauthorized,
      'Your session has expired. Please log in again.',
    ),
  };

  CropObservationException _readStatusException(
    int status, {
    required bool parentLookup,
  }) => switch (status) {
    401 => const CropObservationException(
      CropObservationFailureType.unauthorized,
      'Your session has expired. Please log in again.',
    ),
    404 when parentLookup => const CropObservationException(
      CropObservationFailureType.parentNotFound,
      'Crop cycle not found.',
    ),
    404 => const CropObservationException(
      CropObservationFailureType.observationNotFound,
      'Observation not found.',
    ),
    422 => const CropObservationException(
      CropObservationFailureType.validation,
      'The observation request is invalid.',
    ),
    >= 200 && < 300 => _invalidResponse(),
    _ => const CropObservationException(
      CropObservationFailureType.server,
      'Unable to load observations. Please try again.',
    ),
  };

  CropObservationException _createStatusException(int status) =>
      switch (status) {
        401 => const CropObservationException(
          CropObservationFailureType.unauthorized,
          'Your session has expired. Please log in again.',
        ),
        404 => const CropObservationException(
          CropObservationFailureType.parentNotFound,
          'Crop cycle not found.',
        ),
        422 => const CropObservationException(
          CropObservationFailureType.validation,
          'Please review the observation information and try again.',
        ),
        _ => _ambiguousCreation(),
      };

  static bool _isDefiniteCreateRejection(int status) =>
      status == 401 || status == 404 || status == 422;

  static CropObservationException _ambiguousCreation() =>
      const CropObservationException(
        CropObservationFailureType.ambiguousCreation,
        'The observation may have been saved. Review the observation list before trying again.',
      );

  static CropObservationException _invalidResponse() =>
      const CropObservationException(
        CropObservationFailureType.invalidResponse,
        'AgroCrew returned invalid observation information.',
      );

  static CropObservationException _staleSession() =>
      const CropObservationException(
        CropObservationFailureType.staleSession,
        'This observation response belongs to an earlier session.',
      );

  static Map<String, String> _authorization(String token) => {
    'Authorization': 'Bearer $token',
  };
}

enum CropObservationFailureType {
  unauthorized,
  parentNotFound,
  observationNotFound,
  validation,
  server,
  network,
  timeout,
  invalidResponse,
  staleSession,
  ambiguousCreation,
}

class CropObservationException implements Exception {
  const CropObservationException(this.type, this.message);

  final CropObservationFailureType type;
  final String message;

  @override
  String toString() => message;
}
