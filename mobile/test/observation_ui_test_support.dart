import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_observation_service.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;

class ObservationUiFixture {
  ObservationUiFixture({
    required this.service,
    required this.session,
    required this.authService,
  });

  final CropObservationService service;
  final AuthSession session;
  final AuthService authService;
}

Future<ObservationUiFixture> observationUiFixture(
  MockClientHandler handler, {
  Duration timeout = const Duration(seconds: 1),
}) async {
  final now = DateTime.utc(2026, 11, 29, 12);
  final client = ApiClient(client: MockClient(handler), timeout: timeout);
  final authService = AuthService(client, clock: () => now);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => now,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'access-ui',
      refreshToken: 'refresh-ui',
      issuedAt: now,
      expiresIn: const Duration(hours: 1),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: 7,
      email: 'farmer@example.com',
      name: 'Test Farmer',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: now,
    ),
  );
  return ObservationUiFixture(
    service: CropObservationService(
      apiClient: client,
      session: session,
      authService: authService,
    ),
    session: session,
    authService: authService,
  );
}

Map<String, Object?> observationJson(
  int id, {
  int cropCycleId = 12,
  String date = '2026-11-27',
  String category = 'growth',
  String notes = 'New leaves appeared. 🌱',
}) => {
  'id': id,
  'crop_cycle_id': cropCycleId,
  'observation_date': date,
  'category': category,
  'notes': notes,
  'created_at': '2026-11-28T10:11:12Z',
  'updated_at': '2026-11-28T12:13:14Z',
};

String observationsBody(Iterable<Map<String, Object?>> values) =>
    jsonEncode(values.toList(growable: false));

http.Response jsonHttpResponse(Object value, {int status = 200}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(value)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> replaceObservationUiAccount(
  ObservationUiFixture fixture, {
  int id = 8,
}) async {
  final now = DateTime.utc(2026, 11, 29, 13);
  await fixture.session.establishVerified(
    LoginResponse(
      accessToken: 'replacement-access',
      refreshToken: 'replacement-refresh',
      issuedAt: now,
      expiresIn: const Duration(hours: 1),
      refreshExpiresIn: const Duration(days: 7),
    ),
    UserProfile(
      id: id,
      name: 'Replacement Farmer',
      email: 'replacement@example.com',
      preferredLanguage: 'English',
      isActive: true,
      createdAt: now,
    ),
  );
}
