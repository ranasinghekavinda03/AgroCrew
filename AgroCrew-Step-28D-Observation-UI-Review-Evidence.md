# AgroCrew Step 28D - Observation UI Review Evidence

## 1. Initial Git state

- HEAD: `72da92bf2ecda9f8259d9acc8e4eb6bfe905da95`
- Initial tracked changes: none.
- Pre-existing untracked evidence preserved: Step 28B, Step 28B.1, and Step 28C review evidence documents.
- During implementation and verification, no commit, push, stage, reset, restore, dependency install, database mutation, or historical-file deletion was performed. The user later explicitly requested that Step 28D be split into at least six commits and pushed.

## 2. Existing architecture inspection

The implementation follows the existing AuthenticatedProfileScreen -> MyCropCyclesScreen -> CropCycleDetailsScreen constructor-injection chain. It reuses the existing ApiClient, AuthService, AuthSession generation checks, root-route invalidation, PopScope mutation guards, sanitized service errors, authoritative GET patterns, and MyCropCycles deferred first-page refresh/pagination conventions. The Step 28B endpoint and schema contracts were inspected; no backend code was changed.

## 3. Unexpected POST exception safety audit

ApiClient._decodedRequest catches unexpected Object values after transport dispatch and normalizes them into a sanitized network ApiException. CropObservationService.createObservation catches ApiException, rechecks the captured session generation first, preserves definite HTTP 401/404/422 meanings, and maps all other post-dispatch outcomes to ambiguousCreation without replay. A focused StateError regression test proves one POST, sanitized uncertainty, and no raw transport detail. Production service code did not require modification.

## 4. Timeline pagination and refresh implementation

- First request is limit 20, offset 0; returned server page length advances the next offset.
- Cross-page IDs are deduplicated while backend ordering is preserved.
- Empty/short pages terminate pagination and concurrent requests are guarded.
- Existing records remain visible during secondary loads and recoverable refresh failures.
- A create result requests an authoritative first page; an active first page queues exactly one replacement refresh.
- Session generation, request serial, disposal, parent unavailability, and root invalidation reject stale results.

## 5. Add form validation and creation outcomes

The form sends only observation_date, category, and trimmed notes. Dates remain exact YYYY-MM-DD calendar values and future dates are allowed. Notes use Unicode code-point length: 10,000 accepted, 10,001 rejected. All six stable wire categories are available through readable labels. Submission is synchronously single-flight. Confirmed results and uncertain results are typed; uncertain results lock blind resubmission and offer Inspect Observations. Back and Cancel remain blocked during POST and after uncertainty until the explicit inspection return.

## 6. Observation Details authoritative GET

Details always calls getObservation(cropCycleId, observationId), showing full notes, category, exact observation date, UTC-labelled timestamps, IDs, parent identity, loading, refresh, retry, unavailable, and return states. No Observation PUT or DELETE control exists.

## 7. CropCycle Details navigation integration

The authenticated profile creates one CropObservationService on the existing shared feature ApiClient. MyCropCycles passes it to authoritative CropCycle Details, which exposes Crop Observations only after a valid CropCycle is loaded. Existing Edit, Delete, Back, farm filter, paging, and HTTP 409 delete-conflict behavior remain unchanged.

## 8. Authentication, concurrency, layout, and accessibility

Every new protected screen captures AuthSession generation, listens for replacement/logout, clears protected state, rejects late results, and uses the existing root-route invalidation convention. Tests cover delayed logout completion, one-shot mutations, narrow 320 px, wide desktop, large text, English/Sinhala/Tamil, multiline Unicode, and emoji. A discovered dropdown overflow was corrected with an expanded, ellipsized Material field.

## 9. Exact verification commands and results

| Command | Exit | Result |
|---|---:|---|
| `flutter test test/crop_observation_model_test.dart` | 0 | 41 passed |
| `flutter test test/crop_observation_service_test.dart` | 0 | 36 passed |
| `flutter test test/crop_observations_screen_test.dart` | 0 | 13 passed |
| `flutter test test/add_crop_observation_screen_test.dart` | 0 | 15 passed |
| `flutter test test/crop_observation_details_screen_test.dart` | 0 | 9 passed |
| `flutter test test/crop_cycle_details_screen_test.dart` | 0 | 36 passed |
| `flutter test test/crop_cycle_screens_test.dart` | 0 | 42 passed |
| `flutter test test/crop_cycle_service_test.dart` | 0 | 70 passed |
| `flutter test test/automatic_token_refresh_test.dart` | 0 | 17 passed |
| `flutter test test/logout_session_test.dart` | 0 | 11 passed |
| `flutter analyze` | 0 | No issues found |
| `flutter test --reporter compact` | 0 | 588 passed, 0 failed, 0 skipped |

Development failures corrected before final verification: two test-style analyzer diagnostics, lazy-list test visibility/timing assumptions, and a genuine narrow-layout category dropdown overflow. Final reruns are clean.

## 10. Complete regression summary

The previous baseline was 550 Flutter tests. The final native/widget suite is 588 passing tests: 38 net new tests (37 UI/helper-backed widget cases plus one unexpected-exception service case), zero failures, and zero skips. Backend files were unchanged, so the optional backend suite was not rerun.

## 11. Browser and Android status

No genuine Chrome or Android runtime was run. Verification is Flutter native/widget testing only. Manual real-backend acceptance remains postponed as directed.

## 12. Known limitations

- Offset pagination cannot provide snapshot consistency during concurrent inserts; the UI does not claim that it can.
- An ambiguous POST cannot be matched uniquely to a returned record, so the UI requests inspection without claiming definite presence or absence.
- No live backend persistence, Chrome, or Android claim is made.

## 13. Final Git state

- Step 28D was subsequently divided into seven focused, user-authorized commits on `main`; the original implementation checkpoint was `72da92bf2ecda9f8259d9acc8e4eb6bfe905da95`.
- Modified tracked Dart files: authenticated profile wiring, My Crop Cycles wiring, CropCycle Details integration, and the observation service regression test.
- Step 28D source, tests, wiring, and this evidence document are tracked by the seven focused commits.
- Pre-existing Step 28B/28B.1/28C untracked evidence remains preserved.
- `git diff --check`: exit 0 (only Git LF-to-CRLF informational warnings).

## 14. Complete new and modified Dart source

### `mobile/lib/features/auth/presentation/authenticated_profile_screen.dart`

<!-- SOURCE:mobile/lib/features/auth/presentation/authenticated_profile_screen.dart -->
```dart
import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';
import '../../crops/data/crop_cycle_service.dart';
import '../../crops/data/crop_observation_service.dart';
import '../../crops/presentation/my_crop_cycles_screen.dart';
import '../../farms/data/farm_service.dart';
import '../../farms/presentation/my_farms_screen.dart';
import '../data/auth_service.dart';
import '../data/auth_session.dart';
import '../data/auth_token_store.dart';
import '../data/models/login_response.dart';

class AuthenticatedProfileScreen extends StatefulWidget {
  const AuthenticatedProfileScreen({
    super.key,
    required this.authService,
    required this.session,
    this.pendingTokens,
    this.featureApiClient,
  });

  final AuthService authService;
  final AuthSession session;
  final LoginResponse? pendingTokens;
  final ApiClient? featureApiClient;

  @override
  State<AuthenticatedProfileScreen> createState() =>
      _AuthenticatedProfileScreenState();
}

class _AuthenticatedProfileScreenState
    extends State<AuthenticatedProfileScreen> {
  late bool _isLoading;
  bool _requiresLogin = false;
  bool _isLoggingOut = false;
  String? _errorMessage;
  late final ApiClient _featureApiClient;
  late final bool _ownsFeatureApiClient;
  late final FarmService _farmService;
  late final CropCycleService _cropCycleService;
  late final CropObservationService _cropObservationService;

  @override
  void initState() {
    super.initState();
    _ownsFeatureApiClient = widget.featureApiClient == null;
    _featureApiClient = widget.featureApiClient ?? ApiClient();
    _farmService = FarmService(
      apiClient: _featureApiClient,
      session: widget.session,
      authService: widget.authService,
    );
    _cropCycleService = CropCycleService(
      apiClient: _featureApiClient,
      session: widget.session,
      authService: widget.authService,
    );
    _cropObservationService = CropObservationService(
      apiClient: _featureApiClient,
      session: widget.session,
      authService: widget.authService,
    );
    _isLoading = widget.pendingTokens != null;
    if (_isLoading) _verifyPendingLogin();
  }

  @override
  void dispose() {
    if (_ownsFeatureApiClient) _featureApiClient.close();
    super.dispose();
  }

  Future<void> _verifyPendingLogin() async {
    final tokens = widget.pendingTokens;
    if (tokens == null) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final profile = await widget.authService.getCurrentUser(
        tokens.accessToken,
      );
      await widget.session.establishVerified(tokens, profile);
      if (mounted) setState(() => _isLoading = false);
    } on ProfileException catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _requiresLogin = error.type == ProfileFailureType.unauthorized;
        _errorMessage = error.message;
      });
    } on AuthTokenStoreException catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Your session could not be verified. Please try again.';
      });
    }
  }

  Future<void> _confirmLogout() async {
    if (_isLoggingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out of AgroCrew?'),
        content: const Text('Your session on this device will end.'),
        actions: [
          TextButton(
            key: const Key('logout-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('logout-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Log Out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isLoggingOut) return;
    setState(() => _isLoggingOut = true);
    final result = await widget.session.logout(widget.authService);
    if (!mounted) return;
    if (result.localCleanupSucceeded) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else {
      setState(() => _isLoggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.session.profile;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Your Profile')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _isLoading
                  ? const Column(
                      key: Key('profile-loading'),
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Verifying your profile...'),
                      ],
                    )
                  : profile != null
                  ? Card(
                      key: const Key('authenticated-profile'),
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              size: 52,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 20),
                            Text(
                              'Welcome to AgroCrew!',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 20),
                            Text('Hello, ${profile.name}'),
                            const SizedBox(height: 8),
                            Text('Email: ${profile.email}'),
                            const SizedBox(height: 8),
                            const Text('Status: Authenticated'),
                            const SizedBox(height: 20),
                            Text(
                              'On Android, this verified session can be securely restored and refreshed. Web sessions end on reload.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              key: const Key('my-farms-button'),
                              onPressed: _isLoggingOut
                                  ? null
                                  : () => Navigator.of(context).push<void>(
                                      MaterialPageRoute(
                                        builder: (_) => MyFarmsScreen(
                                          farmService: _farmService,
                                          session: widget.session,
                                        ),
                                      ),
                                    ),
                              icon: const Icon(Icons.agriculture_outlined),
                              label: const Text('My Farms'),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              key: const Key('my-crop-cycles-button'),
                              onPressed: _isLoggingOut
                                  ? null
                                  : () => Navigator.of(context).push<void>(
                                      MaterialPageRoute(
                                        builder: (_) => MyCropCyclesScreen(
                                          cropCycleService: _cropCycleService,
                                          cropObservationService:
                                              _cropObservationService,
                                          farmService: _farmService,
                                          session: widget.session,
                                        ),
                                      ),
                                    ),
                              icon: const Icon(Icons.spa_outlined),
                              label: const Text('My Crop Cycles'),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const Key('logout-button'),
                              onPressed: _isLoggingOut ? null : _confirmLogout,
                              icon: _isLoggingOut
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.logout_rounded),
                              label: Text(
                                _isLoggingOut ? 'Logging Out...' : 'Log Out',
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      key: const Key('profile-error'),
                      children: [
                        Icon(
                          Icons.cloud_off_outlined,
                          size: 48,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(height: 16),
                        Text(_errorMessage ?? 'Unable to verify your profile.'),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          key: Key(
                            _requiresLogin
                                ? 'profile-login-again'
                                : 'profile-retry',
                          ),
                          onPressed: _requiresLogin
                              ? () => Navigator.of(context).pop()
                              : _verifyPendingLogin,
                          icon: Icon(
                            _requiresLogin ? Icons.login : Icons.refresh,
                          ),
                          label: Text(
                            _requiresLogin ? 'Return to Log In' : 'Retry',
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
```

### `mobile/lib/features/crops/presentation/my_crop_cycles_screen.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/my_crop_cycles_screen.dart -->
```dart
import 'dart:async';

import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../../farms/data/farm_service.dart';
import '../data/crop_cycle_service.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_cycle.dart';
import 'add_crop_cycle_screen.dart';
import 'crop_cycle_details_screen.dart';

class MyCropCyclesScreen extends StatefulWidget {
  const MyCropCyclesScreen({
    super.key,
    required this.cropCycleService,
    required this.farmService,
    required this.session,
    this.cropObservationService,
  });

  final CropCycleService cropCycleService;
  final FarmService farmService;
  final AuthSession session;
  final CropObservationService? cropObservationService;

  @override
  State<MyCropCyclesScreen> createState() => _MyCropCyclesScreenState();
}

class _MyCropCyclesScreenState extends State<MyCropCyclesScreen> {
  static const _pageSize = 20;
  final List<CropCycle> _crops = [];
  final Map<int, String> _farmNames = {};

  late final int _sessionGeneration;
  int _cropRequestSerial = 0;
  int _farmRequestSerial = 0;
  bool _routeInvalidating = false;
  bool _firstPageRequestActive = false;
  bool _refreshAfterFirstPage = false;
  Completer<void>? _deferredFirstPageRefresh;
  int? _firstPageRequestFarmId;
  int? _selectedFarmId;
  int _nextOffset = 0;
  int _farmNextOffset = 0;
  bool _initialLoading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _farmLoading = false;
  bool _farmLoadingMore = false;
  bool _farmHasMore = false;
  bool _refreshFarmsAfterCurrentPage = false;
  String? _initialError;
  CropCycleFailureType? _initialErrorType;
  String? _listMessage;
  String? _loadMoreError;
  String? _farmError;
  _FarmRequestKind? _failedFarmRequestKind;
  int? _failedFarmOffset;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    _loadFirstPage();
    _loadFarmPage(_FarmRequestKind.initial);
  }

  @override
  void dispose() {
    _cropRequestSerial += 1;
    _farmRequestSerial += 1;
    widget.session.removeListener(_sessionChanged);
    _completeDeferredFirstPageRefresh();
    super.dispose();
  }

  bool get _sessionIsCurrent =>
      widget.session.isCurrentGeneration(_sessionGeneration);

  void _sessionChanged() {
    if (_sessionIsCurrent || _routeInvalidating) return;
    _invalidateProtectedRoute();
  }

  void _invalidateProtectedRoute() {
    if (_routeInvalidating) return;
    _routeInvalidating = true;
    _cropRequestSerial += 1;
    _farmRequestSerial += 1;
    _completeDeferredFirstPageRefresh();
    if (mounted) {
      setState(() {
        _crops.clear();
        _farmNames.clear();
        _selectedFarmId = null;
        _initialError = null;
        _initialErrorType = null;
        _listMessage = null;
        _loadMoreError = null;
        _farmError = null;
        _initialLoading = true;
        _refreshing = false;
        _firstPageRequestActive = false;
        _firstPageRequestFarmId = null;
        _loadingMore = false;
        _farmLoading = false;
        _farmLoadingMore = false;
        _refreshFarmsAfterCurrentPage = false;
        _failedFarmRequestKind = null;
        _failedFarmOffset = null;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      }
    });
  }

  bool _acceptCropResult(int serial, int? farmId) =>
      mounted &&
      serial == _cropRequestSerial &&
      farmId == _selectedFarmId &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  bool _acceptFarmResult(int serial) =>
      mounted &&
      serial == _farmRequestSerial &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  Future<void> _loadFirstPage({bool refresh = false}) async {
    if (_routeInvalidating || !_sessionIsCurrent) return;
    final farmId = _selectedFarmId;
    if (_firstPageRequestActive && _firstPageRequestFarmId == farmId) return;
    final serial = ++_cropRequestSerial;
    setState(() {
      _firstPageRequestActive = true;
      _firstPageRequestFarmId = farmId;
      _initialError = null;
      _initialErrorType = null;
      _listMessage = null;
      _loadMoreError = null;
      _loadingMore = false;
      if (refresh && _crops.isNotEmpty) {
        _refreshing = true;
      } else {
        _initialLoading = true;
      }
    });
    try {
      final page = await widget.cropCycleService.listCropCycles(
        limit: _pageSize,
        farmId: farmId,
      );
      if (!_acceptCropResult(serial, farmId)) return;
      setState(() {
        _crops
          ..clear()
          ..addAll(page.crops);
        _nextOffset = page.nextOffset;
        _hasMore = page.hasMore;
        _initialLoading = false;
        _refreshing = false;
        _firstPageRequestActive = false;
        _firstPageRequestFarmId = null;
      });
      await _runDeferredRefresh();
    } on CropCycleException catch (error) {
      if (!_acceptCropResult(serial, farmId)) return;
      if (error.type == CropCycleFailureType.staleSession ||
          error.type == CropCycleFailureType.unauthorized) {
        _invalidateProtectedRoute();
        return;
      }
      if (error.type == CropCycleFailureType.notFound && farmId != null) {
        _showSelectedFarmUnavailable();
        return;
      }
      setState(() {
        _initialLoading = false;
        _refreshing = false;
        _firstPageRequestActive = false;
        _firstPageRequestFarmId = null;
        if (_crops.isEmpty) {
          _initialError = error.message;
          _initialErrorType = error.type;
        } else {
          _listMessage = error.message;
        }
      });
      await _runDeferredRefresh();
    }
  }

  Future<void> _runDeferredRefresh() async {
    if (!_refreshAfterFirstPage ||
        !mounted ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      if (_routeInvalidating || !_sessionIsCurrent) {
        _completeDeferredFirstPageRefresh();
      }
      return;
    }
    _refreshAfterFirstPage = false;
    await _loadFirstPage(refresh: true);
    _completeDeferredFirstPageRefresh();
  }

  Future<void> _refreshAfterDetailsResult() {
    if (_firstPageRequestActive && _firstPageRequestFarmId == _selectedFarmId) {
      _refreshAfterFirstPage = true;
      final completer = _deferredFirstPageRefresh ??= Completer<void>();
      return completer.future;
    }
    return _loadFirstPage(refresh: true);
  }

  void _completeDeferredFirstPageRefresh() {
    final completer = _deferredFirstPageRefresh;
    _deferredFirstPageRefresh = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> _loadMore() async {
    if (_routeInvalidating ||
        _loadingMore ||
        _initialLoading ||
        _refreshing ||
        !_hasMore ||
        !_sessionIsCurrent) {
      return;
    }
    final serial = _cropRequestSerial;
    final farmId = _selectedFarmId;
    final offset = _nextOffset;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final page = await widget.cropCycleService.listCropCycles(
        limit: _pageSize,
        offset: offset,
        farmId: farmId,
      );
      if (!_acceptCropResult(serial, farmId)) return;
      final existingIds = _crops.map((crop) => crop.id).toSet();
      setState(() {
        for (final crop in page.crops) {
          if (existingIds.add(crop.id)) _crops.add(crop);
        }
        _nextOffset = page.nextOffset;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } on CropCycleException catch (error) {
      if (!_acceptCropResult(serial, farmId)) return;
      if (error.type == CropCycleFailureType.staleSession ||
          error.type == CropCycleFailureType.unauthorized) {
        _invalidateProtectedRoute();
        return;
      }
      if (error.type == CropCycleFailureType.notFound && farmId != null) {
        _showSelectedFarmUnavailable();
        return;
      }
      setState(() {
        _loadingMore = false;
        _loadMoreError = error.message;
      });
    }
  }

  Future<void> _changeFarm(int? farmId) async {
    if (_routeInvalidating || farmId == _selectedFarmId || !_sessionIsCurrent) {
      return;
    }
    _cropRequestSerial += 1;
    setState(() {
      _firstPageRequestActive = false;
      _firstPageRequestFarmId = null;
      _selectedFarmId = farmId;
      _crops.clear();
      _initialError = null;
      _initialErrorType = null;
      _listMessage = null;
      _loadMoreError = null;
      _nextOffset = 0;
      _hasMore = false;
      _initialLoading = true;
      _refreshing = false;
      _loadingMore = false;
    });
    await _loadFirstPage();
  }

  void _showSelectedFarmUnavailable() {
    if (!mounted || _routeInvalidating) return;
    setState(() {
      _crops.clear();
      _nextOffset = 0;
      _hasMore = false;
      _initialLoading = false;
      _refreshing = false;
      _firstPageRequestActive = false;
      _firstPageRequestFarmId = null;
      _loadingMore = false;
      _loadMoreError = null;
      _listMessage = null;
      _initialError = 'Crop cycle or farm not found.';
      _initialErrorType = CropCycleFailureType.notFound;
    });
  }

  Future<void> _loadFarmPage(_FarmRequestKind kind, {int? retryOffset}) async {
    if (_routeInvalidating || !_sessionIsCurrent) {
      return;
    }
    if (_farmLoading || _farmLoadingMore) {
      if (kind == _FarmRequestKind.refresh) {
        _refreshFarmsAfterCurrentPage = true;
      }
      return;
    }
    final reset = kind != _FarmRequestKind.more;
    final serial = reset ? ++_farmRequestSerial : _farmRequestSerial;
    final offset = reset ? 0 : (retryOffset ?? _farmNextOffset);
    setState(() {
      _farmError = null;
      _failedFarmRequestKind = null;
      _failedFarmOffset = null;
      if (reset) {
        _farmLoading = true;
      } else {
        _farmLoadingMore = true;
      }
    });
    try {
      final page = await widget.farmService.listFarms(
        limit: _pageSize,
        offset: offset,
      );
      if (!_acceptFarmResult(serial)) return;
      setState(() {
        if (reset) _farmNames.clear();
        for (final farm in page.farms) {
          _farmNames[farm.id] = farm.name;
        }
        _farmNextOffset = offset + page.farms.length;
        _farmHasMore = page.hasMore;
        _farmLoading = false;
        _farmLoadingMore = false;
        _failedFarmRequestKind = null;
        _failedFarmOffset = null;
      });
      await _runDeferredFarmRefresh();
    } on FarmException catch (error) {
      if (!_acceptFarmResult(serial)) return;
      if (error.type == FarmFailureType.staleSession ||
          error.type == FarmFailureType.unauthorized) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _farmLoading = false;
        _farmLoadingMore = false;
        _farmError = error.message;
        _failedFarmRequestKind = kind;
        _failedFarmOffset = offset;
      });
      await _runDeferredFarmRefresh();
    }
  }

  Future<void> _runDeferredFarmRefresh() async {
    if (!_refreshFarmsAfterCurrentPage ||
        !mounted ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    _refreshFarmsAfterCurrentPage = false;
    await _loadFarmPage(_FarmRequestKind.refresh);
  }

  void _retryFarmPage() {
    final kind = _failedFarmRequestKind;
    if (kind == null) return;
    _loadFarmPage(kind, retryOffset: _failedFarmOffset);
  }

  String _farmLabel(int farmId) => _farmNames[farmId] ?? 'Farm #$farmId';

  Future<void> _openCropCycle(CropCycle crop) async {
    if (_routeInvalidating || !_sessionIsCurrent) return;
    final result = await Navigator.of(context).push<CropCycleDetailsResult>(
      MaterialPageRoute(
        builder: (_) => CropCycleDetailsScreen(
          cropCycleService: widget.cropCycleService,
          cropObservationService: widget.cropObservationService,
          session: widget.session,
          cropCycleId: crop.id,
          knownFarmId: crop.farmId,
          knownFarmName: _farmNames[crop.farmId],
        ),
      ),
    );
    if (!mounted ||
        result == null ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    await _refreshAfterDetailsResult();
    if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
    final refreshSucceeded = _initialError == null && _listMessage == null;
    final message = refreshSucceeded
        ? switch (result) {
            CropCycleDetailsResult.updated => 'Crop cycle changes refreshed.',
            CropCycleDetailsResult.deleted =>
              'Crop cycle deleted successfully.',
            CropCycleDetailsResult.unavailable =>
              'The unavailable crop cycle was removed from the current list.',
            CropCycleDetailsResult.uncertain => 'The mutation outcome was not confirmed. Review the refreshed list before trying again.',
          }
        : switch (result) {
            CropCycleDetailsResult.updated => 'The crop cycle was updated, but the list refresh failed. Retry the list refresh.',
            CropCycleDetailsResult.deleted => 'Crop cycle deleted successfully, but the list refresh failed. Retry the list refresh.',
            CropCycleDetailsResult.unavailable => 'The crop cycle is unavailable, but the list refresh failed. Retry the list refresh.',
            CropCycleDetailsResult.uncertain => 'The mutation outcome was not confirmed, and the list refresh failed. Retry the list refresh before trying another mutation.',
          };
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addCropCycle() async {
    if (_routeInvalidating || !_sessionIsCurrent) return;
    final result = await Navigator.of(context).push<AddCropCycleResult>(
      MaterialPageRoute(
        builder: (_) => AddCropCycleScreen(
          cropCycleService: widget.cropCycleService,
          farmService: widget.farmService,
          session: widget.session,
          initialFarmId: _selectedFarmId,
        ),
      ),
    );
    if (!mounted ||
        result == null ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    final farmRefresh = _loadFarmPage(_FarmRequestKind.refresh);
    if (_firstPageRequestActive) {
      _refreshAfterFirstPage = true;
    } else {
      await _loadFirstPage(refresh: true);
    }
    await farmRefresh;
    if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
    final created = result.cropCycle;
    final hiddenByFilter =
        created != null &&
        _selectedFarmId != null &&
        created.farmId != _selectedFarmId;
    final message = result.uncertain
        ? 'Crop cycle creation was not confirmed. Review My Crop Cycles before trying again.'
        : hiddenByFilter
        ? 'Crop cycle created, but it is hidden by the current farm filter.'
        : 'Crop cycle created successfully.';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('My Crop Cycles'),
      actions: [
        IconButton(
          key: const Key('add-crop-cycle-button'),
          tooltip: 'Add Crop Cycle',
          onPressed: _routeInvalidating ? null : _addCropCycle,
          icon: const Icon(Icons.add_circle_outline),
        ),
        IconButton(
          key: const Key('crop-cycles-refresh'),
          tooltip: 'Refresh crop cycles',
          onPressed: _initialLoading || _refreshing
              ? null
              : () => _loadFirstPage(refresh: true),
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            children: [
              _FarmFilterPanel(
                selectedFarmId: _selectedFarmId,
                farmNames: _farmNames,
                loading: _farmLoading,
                loadingMore: _farmLoadingMore,
                hasMore: _farmHasMore,
                error: _farmError,
                onChanged: _changeFarm,
                onLoadMore: () => _loadFarmPage(_FarmRequestKind.more),
                onRetry: _retryFarmPage,
                onRefresh: () => _loadFarmPage(_FarmRequestKind.refresh),
              ),
              Expanded(child: _body()),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _body() {
    if (_initialLoading) {
      return const Center(
        child: Column(
          key: Key('crop-cycles-loading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Loading your crop cycles...'),
          ],
        ),
      );
    }
    if (_initialError != null) {
      final unavailableFarm =
          _selectedFarmId != null &&
          _initialErrorType == CropCycleFailureType.notFound;
      return _RefreshableMessage(
        key: const Key('crop-cycles-error'),
        icon: unavailableFarm
            ? Icons.location_off_outlined
            : Icons.cloud_off_outlined,
        title: unavailableFarm ? 'This farm is unavailable.' : _initialError!,
        subtitle: unavailableFarm
            ? 'Refresh farms or return to All Farms.'
            : null,
        primaryLabel: unavailableFarm ? 'All Farms' : 'Retry',
        onPrimary: unavailableFarm
            ? () => _changeFarm(null)
            : () => _loadFirstPage(),
        onRefresh: () => _loadFirstPage(refresh: true),
      );
    }
    if (_crops.isEmpty) {
      return _RefreshableMessage(
        key: const Key('crop-cycles-empty'),
        icon: Icons.spa_outlined,
        title: _selectedFarmId == null
            ? 'No crop cycles yet.'
            : 'No crop cycles found for this farm.',
        subtitle: _selectedFarmId == null
            ? 'Crop cycles will appear here when they are available.'
            : 'Choose another farm or refresh this list.',
        primaryLabel: _selectedFarmId == null ? 'Refresh' : 'All Farms',
        onPrimary: _selectedFarmId == null
            ? () => _loadFirstPage(refresh: true)
            : () => _changeFarm(null),
        onRefresh: () => _loadFirstPage(refresh: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadFirstPage(refresh: true),
      child: ListView.builder(
        key: const Key('crop-cycles-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        itemCount:
            _crops.length +
            (_listMessage == null ? 0 : 1) +
            (_hasMore || _loadMoreError != null ? 1 : 0),
        itemBuilder: (context, index) {
          if (index < _crops.length) {
            final crop = _crops[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _CropCycleCard(
                crop: crop,
                farmLabel: _farmLabel(crop.farmId),
                onTap: () => _openCropCycle(crop),
              ),
            );
          }
          var extraIndex = index - _crops.length;
          if (_listMessage != null) {
            if (extraIndex == 0) {
              return _InlineNotice(
                key: const Key('crop-cycles-refresh-error'),
                message: _listMessage!,
                actionLabel: 'Retry',
                onAction: () => _loadFirstPage(refresh: true),
              );
            }
            extraIndex -= 1;
          }
          if (_loadMoreError != null) {
            return _InlineNotice(
              key: const Key('crop-cycles-load-more-error'),
              message: _loadMoreError!,
              actionLabel: 'Retry',
              onAction: _loadMore,
            );
          }
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton.icon(
                key: const Key('crop-cycles-load-more'),
                onPressed: _loadingMore || _refreshing || _initialLoading
                    ? null
                    : _loadMore,
                icon: _loadingMore
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.expand_more),
                label: Text(_loadingMore ? 'Loading...' : 'Load More'),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FarmFilterPanel extends StatelessWidget {
  const _FarmFilterPanel({
    required this.selectedFarmId,
    required this.farmNames,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.onChanged,
    required this.onLoadMore,
    required this.onRetry,
    required this.onRefresh,
  });

  final int? selectedFarmId;
  final Map<int, String> farmNames;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final ValueChanged<int?> onChanged;
  final VoidCallback onLoadMore;
  final VoidCallback onRetry;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final selectedValue = selectedFarmId ?? -1;
    final entries = farmNames.entries.toList(growable: false);
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: const Key('crop-cycles-farm-filter'),
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('farm-filter-value-$selectedValue'),
                      initialValue: selectedValue,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Farm filter',
                        prefixIcon: Icon(Icons.filter_alt_outlined),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: -1,
                          child: Text('All Farms'),
                        ),
                        if (selectedFarmId != null &&
                            !farmNames.containsKey(selectedFarmId))
                          DropdownMenuItem(
                            value: selectedFarmId,
                            child: Text('Farm #$selectedFarmId'),
                          ),
                        for (final entry in entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              '${entry.value} (Farm #${entry.key})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) =>
                          onChanged(value == -1 ? null : value),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('farm-metadata-refresh'),
                  tooltip: 'Refresh farms',
                  onPressed: loading || loadingMore ? null : onRefresh,
                  icon: const Icon(Icons.sync),
                ),
              ],
            ),
            if (loading)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(
                  key: Key('farm-metadata-loading'),
                ),
              )
            else if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        error!,
                        key: const Key('farm-metadata-error'),
                      ),
                    ),
                    TextButton(
                      key: const Key('farm-metadata-retry'),
                      onPressed: onRetry,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (hasMore)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('farm-metadata-load-more'),
                  onPressed: loadingMore ? null : onLoadMore,
                  icon: loadingMore
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_location_alt_outlined),
                  label: Text(
                    loadingMore ? 'Loading farms...' : 'Load more farms',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CropCycleCard extends StatelessWidget {
  const _CropCycleCard({
    required this.crop,
    required this.farmLabel,
    required this.onTap,
  });

  final CropCycle crop;
  final String farmLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _statusPresentation(crop.status, theme.colorScheme);
    return Card(
      key: Key('crop-cycle-card-${crop.id}'),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        label: 'View ${crop.cropType} crop cycle details',
        child: InkWell(
          key: Key('open-crop-cycle-${crop.id}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        crop.cropType,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Chip(
                      avatar: Icon(
                        status.icon,
                        size: 18,
                        color: status.foreground,
                      ),
                      label: Text(status.label),
                      labelStyle: TextStyle(color: status.foreground),
                      backgroundColor: status.background,
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                if (crop.variety != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    crop.variety!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                ],
                const SizedBox(height: 10),
                _InfoLine(icon: Icons.agriculture_outlined, text: farmLabel),
                _InfoLine(
                  icon: Icons.event_available_outlined,
                  text: 'Planting: ${_formatDate(crop.plantingDate)}',
                ),
                if (crop.expectedHarvestDate != null)
                  _InfoLine(
                    icon: Icons.event_note_outlined,
                    text:
                        'Expected harvest: ${_formatDate(crop.expectedHarvestDate!)}',
                  ),
                if (crop.plantCount != null)
                  _InfoLine(
                    icon: Icons.numbers_outlined,
                    text: 'Plant count: ${crop.plantCount}',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 18,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _RefreshableMessage extends StatelessWidget {
  const _RefreshableMessage({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.primaryLabel,
    required this.onPrimary,
    required this.onRefresh,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.55,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(title, textAlign: TextAlign.center),
                  if (subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(subtitle!, textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(onPressed: onPrimary, child: Text(primaryLabel)),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    super.key,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.errorContainer,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          TextButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    ),
  );
}

String _formatDate(DateTime value) {
  String pad(int part) => part.toString().padLeft(2, '0');
  return '${value.year.toString().padLeft(4, '0')}-${pad(value.month)}-${pad(value.day)}';
}

_StatusPresentation _statusPresentation(
  CropStatus status,
  ColorScheme colors,
) => switch (status) {
  CropStatus.planned => _StatusPresentation(
    'Planned',
    Icons.schedule_outlined,
    colors.secondaryContainer,
    colors.onSecondaryContainer,
  ),
  CropStatus.active => _StatusPresentation(
    'Active',
    Icons.eco_outlined,
    colors.primaryContainer,
    colors.onPrimaryContainer,
  ),
  CropStatus.harvested => _StatusPresentation(
    'Harvested',
    Icons.task_alt_outlined,
    colors.tertiaryContainer,
    colors.onTertiaryContainer,
  ),
  CropStatus.cancelled => _StatusPresentation(
    'Cancelled',
    Icons.cancel_outlined,
    colors.errorContainer,
    colors.onErrorContainer,
  ),
};

class _StatusPresentation {
  const _StatusPresentation(
    this.label,
    this.icon,
    this.background,
    this.foreground,
  );

  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
}

enum _FarmRequestKind { initial, refresh, more }
```

### `mobile/lib/features/crops/presentation/crop_cycle_details_screen.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/crop_cycle_details_screen.dart -->
```dart
import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_cycle_service.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_cycle.dart';
import 'edit_crop_cycle_screen.dart';
import 'crop_observations_screen.dart';

enum CropCycleDetailsResult { updated, deleted, unavailable, uncertain }

class CropCycleDetailsScreen extends StatefulWidget {
  const CropCycleDetailsScreen({
    super.key,
    required this.cropCycleService,
    required this.session,
    required this.cropCycleId,
    this.cropObservationService,
    this.knownFarmId,
    this.knownFarmName,
  });

  final CropCycleService cropCycleService;
  final AuthSession session;
  final int cropCycleId;
  final CropObservationService? cropObservationService;
  final int? knownFarmId;
  final String? knownFarmName;

  @override
  State<CropCycleDetailsScreen> createState() => _CropCycleDetailsScreenState();
}

class _CropCycleDetailsScreenState extends State<CropCycleDetailsScreen> {
  late final int _sessionGeneration;
  int _requestSerial = 0;
  CropCycle? _crop;
  CropCycleFailureType? _errorType;
  String? _error;
  bool _loading = true;
  bool _refreshing = false;
  bool _routeInvalidating = false;
  bool _deleting = false;
  bool _inspectionRequired = false;
  bool _returningResult = false;
  String? _mutationError;
  CropCycleDetailsResult? _pendingResult;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    if (widget.cropCycleId <= 0) {
      _loading = false;
      _errorType = CropCycleFailureType.validation;
      _error = 'The crop cycle ID is invalid.';
    } else if (!_sessionIsCurrent) {
      _invalidateProtectedRoute();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _requestSerial += 1;
    widget.session.removeListener(_sessionChanged);
    super.dispose();
  }

  bool get _sessionIsCurrent =>
      widget.session.isCurrentGeneration(_sessionGeneration);

  void _sessionChanged() {
    if (_sessionIsCurrent || _routeInvalidating) return;
    _invalidateProtectedRoute();
  }

  void _invalidateProtectedRoute() {
    if (_routeInvalidating) return;
    _routeInvalidating = true;
    _requestSerial += 1;
    if (mounted) {
      setState(() {
        _crop = null;
        _error = null;
        _errorType = null;
        _loading = true;
        _refreshing = false;
        _deleting = false;
        _inspectionRequired = false;
        _mutationError = null;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      }
    });
  }

  bool _acceptResult(int serial) =>
      mounted &&
      serial == _requestSerial &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  Future<void> _load() async {
    if (_routeInvalidating ||
        _deleting ||
        !_sessionIsCurrent ||
        widget.cropCycleId <= 0) {
      return;
    }
    final serial = ++_requestSerial;
    setState(() {
      _error = null;
      _errorType = null;
      if (_crop == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
    });
    try {
      final crop = await widget.cropCycleService.getCropCycle(
        widget.cropCycleId,
      );
      if (!_acceptResult(serial)) return;
      setState(() {
        _crop = crop;
        _loading = false;
        _refreshing = false;
        _inspectionRequired = false;
        _mutationError = null;
      });
    } on CropCycleException catch (error) {
      if (!_acceptResult(serial)) return;
      if (error.type == CropCycleFailureType.unauthorized ||
          error.type == CropCycleFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        if (error.type == CropCycleFailureType.notFound) {
          _crop = null;
          _inspectionRequired = false;
          _pendingResult = CropCycleDetailsResult.unavailable;
        }
        _loading = false;
        _refreshing = false;
        _errorType = error.type;
        _error = error.type == CropCycleFailureType.notFound
            ? 'This crop cycle is unavailable.'
            : error.message;
      });
    } on Object {
      if (!_acceptResult(serial)) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _errorType = CropCycleFailureType.server;
        _error = 'AgroCrew could not load this crop cycle. Please try again.';
      });
    }
  }

  Future<void> _edit() async {
    final crop = _crop;
    if (crop == null ||
        _deleting ||
        _inspectionRequired ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    final result = await Navigator.of(context).push<EditCropCycleResult>(
      MaterialPageRoute(
        builder: (_) => EditCropCycleScreen(
          cropCycleService: widget.cropCycleService,
          session: widget.session,
          cropCycle: crop,
          farmLabel: _farmLabel(crop),
        ),
      ),
    );
    if (!mounted ||
        result == null ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    switch (result.outcome) {
      case EditCropCycleOutcome.confirmed:
        setState(() {
          _crop = result.cropCycle!;
          _pendingResult = CropCycleDetailsResult.updated;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Crop cycle updated successfully.')),
        );
      case EditCropCycleOutcome.uncertain:
        setState(() {
          _inspectionRequired = true;
          _pendingResult = CropCycleDetailsResult.uncertain;
          _mutationError = 'The update outcome could not be confirmed. Inspect authoritative details before editing or deleting this record.';
        });
      case EditCropCycleOutcome.unavailable:
        setState(() => _pendingResult = CropCycleDetailsResult.unavailable);
    }
    await _load();
  }

  Future<void> _openObservations() async {
    final crop = _crop;
    final service = widget.cropObservationService;
    if (crop == null ||
        service == null ||
        _routeInvalidating ||
        !_sessionIsCurrent ||
        _deleting ||
        _inspectionRequired) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CropObservationsScreen(
          cropCycleId: crop.id,
          cropLabel: crop.cropType,
          observationService: service,
          session: widget.session,
        ),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final crop = _crop;
    if (crop == null ||
        _deleting ||
        _inspectionRequired ||
        _refreshing ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Crop Cycle?'),
        content: Text(
          'Delete the "${crop.cropType}" CropCycle record? This removes this CropCycle record and cannot be undone.',
        ),
        actions: [
          TextButton(
            key: const Key('delete-crop-cycle-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('delete-crop-cycle-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete Crop Cycle'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _deleting ||
        _refreshing ||
        !_sessionIsCurrent ||
        _routeInvalidating) {
      return;
    }
    setState(() {
      _deleting = true;
      _mutationError = null;
    });
    // Any GET issued before this mutation cannot establish its outcome.
    _requestSerial += 1;
    try {
      await widget.cropCycleService.deleteCropCycle(widget.cropCycleId);
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      setState(() => _deleting = false);
      _returnWithResult(CropCycleDetailsResult.deleted);
    } on CropCycleException catch (error) {
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      if (error.type == CropCycleFailureType.unauthorized ||
          error.type == CropCycleFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _deleting = false;
        if (error.type == CropCycleFailureType.notFound) {
          _crop = null;
          _errorType = CropCycleFailureType.notFound;
          _error = 'This crop cycle is unavailable.';
          _pendingResult = CropCycleDetailsResult.unavailable;
          _mutationError = null;
        } else if (error.type == CropCycleFailureType.ambiguousDeletion) {
          _inspectionRequired = true;
          _pendingResult = CropCycleDetailsResult.uncertain;
          _mutationError = 'The deletion outcome could not be confirmed. Refresh authoritative details or return to My Crop Cycles for inspection before trying again.';
        } else {
          _mutationError = error.message;
        }
      });
    } on Object {
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      setState(() {
        _deleting = false;
        _inspectionRequired = true;
        _pendingResult = CropCycleDetailsResult.uncertain;
        _mutationError = 'The deletion outcome could not be confirmed. Refresh authoritative details or return to My Crop Cycles for inspection before trying again.';
      });
    }
  }

  void _returnWithResult(CropCycleDetailsResult result) {
    if (_returningResult) return;
    setState(() => _returningResult = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_deleting && (_pendingResult == null || _returningResult),
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && !_deleting && _pendingResult != null) {
        _returnWithResult(_pendingResult!);
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Crop Cycle Details'),
        actions: [
          IconButton(
            key: const Key('crop-cycle-details-refresh'),
            tooltip: 'Refresh crop cycle details',
            onPressed:
                _routeInvalidating || widget.cropCycleId <= 0 || _deleting
                ? null
                : _load,
            icon: _refreshing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _body(),
          ),
        ),
      ),
    ),
  );

  Widget _body() {
    if (_loading && _crop == null) {
      return const Center(
        child: Column(
          key: Key('crop-cycle-details-loading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Loading crop cycle details...'),
          ],
        ),
      );
    }
    if (_crop == null) return _errorBody();
    return _details(_crop!);
  }

  Widget _errorBody() {
    final unavailable = _errorType == CropCycleFailureType.notFound;
    return ListView(
      key: Key(
        unavailable
            ? 'crop-cycle-details-unavailable'
            : 'crop-cycle-details-error',
      ),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.55,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  unavailable
                      ? Icons.hide_source_outlined
                      : Icons.cloud_off_outlined,
                  size: 56,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  _error ?? 'Unable to load this crop cycle.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (unavailable)
                  FilledButton.icon(
                    key: const Key('return-to-crop-cycles-button'),
                    onPressed: () => _returnWithResult(
                      _pendingResult ?? CropCycleDetailsResult.unavailable,
                    ),
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Return to My Crop Cycles'),
                  )
                else
                  FilledButton.icon(
                    key: const Key('crop-cycle-details-retry'),
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _details(CropCycle crop) {
    final status = _statusPresentation(
      crop.status,
      Theme.of(context).colorScheme,
    );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const Key('crop-cycle-details-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.spa_outlined,
                    size: 46,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    crop.cropType,
                    key: const Key('crop-cycle-details-crop-type'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Chip(
                    key: const Key('crop-cycle-details-status'),
                    avatar: Icon(
                      status.icon,
                      size: 18,
                      color: status.foreground,
                    ),
                    label: Text(status.label),
                    labelStyle: TextStyle(color: status.foreground),
                    backgroundColor: status.background,
                    side: BorderSide.none,
                  ),
                ],
              ),
            ),
          ),
          if (_refreshing) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(
              key: Key('crop-cycle-details-refreshing'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            _InlineError(message: _error!, onRetry: _load),
          ],
          if (_mutationError != null) ...[
            const SizedBox(height: 12),
            Material(
              key: const Key('crop-cycle-mutation-error'),
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_mutationError!),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Crop information',
            children: [
              _DetailRow(label: 'Farm', value: _farmLabel(crop)),
              _DetailRow(label: 'Variety', value: _optional(crop.variety)),
              _DetailRow(
                label: 'Plant count',
                value: crop.plantCount?.toString() ?? 'Not provided',
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Dates',
            children: [
              _DetailRow(
                label: 'Planting date',
                value: _formatCalendarDate(crop.plantingDate),
              ),
              _DetailRow(
                label: 'Expected harvest date',
                value: crop.expectedHarvestDate == null
                    ? 'Not provided'
                    : _formatCalendarDate(crop.expectedHarvestDate!),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Notes',
            children: [
              _DetailRow(label: 'Notes', value: _optional(crop.notes)),
            ],
          ),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'Record information',
            children: [
              _DetailRow(label: 'Crop cycle ID', value: '${crop.id}'),
              _DetailRow(
                label: 'Created (UTC)',
                value: _formatTimestamp(crop.createdAt),
              ),
              _DetailRow(
                label: 'Last updated (UTC)',
                value: _formatTimestamp(crop.updatedAt),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_inspectionRequired) ...[
            FilledButton.icon(
              key: const Key('inspect-after-delete-button'),
              onPressed: _refreshing ? null : _load,
              icon: const Icon(Icons.manage_search_outlined),
              label: const Text('Retry Authoritative Details'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('return-after-uncertain-delete-button'),
              onPressed: () =>
                  _returnWithResult(CropCycleDetailsResult.uncertain),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Return to My Crop Cycles'),
            ),
          ] else ...[
            if (widget.cropObservationService != null) ...[
              FilledButton.tonalIcon(
                key: const Key('crop-observations-button'),
                onPressed: _deleting || _refreshing ? null : _openObservations,
                icon: const Icon(Icons.timeline_outlined),
                label: const Text('Crop Observations'),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton.icon(
              key: const Key('edit-crop-cycle-button'),
              onPressed: _deleting || _refreshing ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit Crop Cycle'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('delete-crop-cycle-button'),
              onPressed: _deleting || _refreshing ? null : _confirmDelete,
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(color: Theme.of(context).colorScheme.error),
              ),
              icon: _deleting
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline),
              label: Text(_deleting ? 'Deleting...' : 'Delete Crop Cycle'),
            ),
          ],
        ],
      ),
    );
  }

  String _farmLabel(CropCycle crop) {
    final name = widget.knownFarmName?.trim();
    if (widget.knownFarmId == crop.farmId && name != null && name.isNotEmpty) {
      return '$name (Farm #${crop.farmId})';
    }
    return 'Farm #${crop.farmId}';
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        SelectableText(value),
      ],
    ),
  );
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('crop-cycle-details-refresh-error'),
    color: Theme.of(context).colorScheme.errorContainer,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    ),
  );
}

String _optional(String? value) =>
    value?.trim().isNotEmpty == true ? value! : 'Not provided';

String _formatCalendarDate(DateTime value) {
  String pad(int number, int width) => number.toString().padLeft(width, '0');
  return '${pad(value.year, 4)}-${pad(value.month, 2)}-${pad(value.day, 2)}';
}

String _formatTimestamp(DateTime value) {
  final utc = value.toUtc();
  String pad(int number, int width) => number.toString().padLeft(width, '0');
  return '${pad(utc.year, 4)}-${pad(utc.month, 2)}-${pad(utc.day, 2)} '
      '${pad(utc.hour, 2)}:${pad(utc.minute, 2)}:${pad(utc.second, 2)} UTC';
}

_StatusPresentation _statusPresentation(
  CropStatus status,
  ColorScheme colors,
) => switch (status) {
  CropStatus.planned => _StatusPresentation(
    'Planned',
    Icons.schedule_outlined,
    colors.secondaryContainer,
    colors.onSecondaryContainer,
  ),
  CropStatus.active => _StatusPresentation(
    'Active',
    Icons.eco_outlined,
    colors.primaryContainer,
    colors.onPrimaryContainer,
  ),
  CropStatus.harvested => _StatusPresentation(
    'Harvested',
    Icons.task_alt_outlined,
    colors.tertiaryContainer,
    colors.onTertiaryContainer,
  ),
  CropStatus.cancelled => _StatusPresentation(
    'Cancelled',
    Icons.cancel_outlined,
    colors.errorContainer,
    colors.onErrorContainer,
  ),
};

class _StatusPresentation {
  const _StatusPresentation(
    this.label,
    this.icon,
    this.background,
    this.foreground,
  );

  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
}
```

### `mobile/lib/features/crops/presentation/crop_observation_labels.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/crop_observation_labels.dart -->
```dart
import '../data/models/crop_observation.dart';

String cropObservationCategoryLabel(CropObservationCategory value) =>
    switch (value) {
      CropObservationCategory.general => 'General',
      CropObservationCategory.growth => 'Growth',
      CropObservationCategory.irrigation => 'Irrigation',
      CropObservationCategory.pestOrDiseaseSymptom =>
        'Pest or Disease Symptoms',
      CropObservationCategory.soil => 'Soil',
      CropObservationCategory.other => 'Other',
    };
```

### `mobile/lib/features/crops/presentation/crop_observations_screen.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/crop_observations_screen.dart -->
```dart
import 'dart:async';

import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_observation.dart';
import 'add_crop_observation_screen.dart';
import 'crop_observation_details_screen.dart';
import 'crop_observation_labels.dart';

class CropObservationsScreen extends StatefulWidget {
  const CropObservationsScreen({
    super.key,
    required this.cropCycleId,
    required this.observationService,
    required this.session,
    this.cropLabel,
  });

  final int cropCycleId;
  final String? cropLabel;
  final CropObservationService observationService;
  final AuthSession session;

  @override
  State<CropObservationsScreen> createState() => _CropObservationsScreenState();
}

class _CropObservationsScreenState extends State<CropObservationsScreen> {
  static const _pageSize = 20;
  final List<CropObservation> _observations = [];
  late final int _sessionGeneration;
  int _requestSerial = 0;
  int _nextOffset = 0;
  bool _firstPageActive = false;
  bool _refreshAfterFirstPage = false;
  Completer<void>? _deferredRefresh;
  bool _loading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _routeInvalidating = false;
  bool _parentUnavailable = false;
  String? _initialError;
  String? _refreshError;
  String? _loadMoreError;
  String? _inspectionMessage;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    if (widget.cropCycleId <= 0) {
      _loading = false;
      _parentUnavailable = true;
    } else if (!_sessionIsCurrent) {
      _invalidateProtectedRoute();
    } else {
      _loadFirstPage();
    }
  }

  @override
  void dispose() {
    _requestSerial += 1;
    widget.session.removeListener(_sessionChanged);
    _completeDeferredRefresh();
    super.dispose();
  }

  bool get _sessionIsCurrent =>
      widget.session.isCurrentGeneration(_sessionGeneration);

  bool _accept(int serial) =>
      mounted &&
      serial == _requestSerial &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  void _sessionChanged() {
    if (!_sessionIsCurrent) _invalidateProtectedRoute();
  }

  void _invalidateProtectedRoute() {
    if (_routeInvalidating) return;
    _routeInvalidating = true;
    _requestSerial += 1;
    _completeDeferredRefresh();
    if (mounted) {
      setState(() {
        _observations.clear();
        _loading = true;
        _refreshing = false;
        _loadingMore = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      }
    });
  }

  Future<void> _loadFirstPage({bool refresh = false}) async {
    if (_routeInvalidating || !_sessionIsCurrent || widget.cropCycleId <= 0) {
      return;
    }
    if (_firstPageActive) {
      if (refresh) {
        _refreshAfterFirstPage = true;
        return (_deferredRefresh ??= Completer<void>()).future;
      }
      return;
    }
    final serial = ++_requestSerial;
    setState(() {
      _firstPageActive = true;
      _initialError = null;
      _refreshError = null;
      _loadMoreError = null;
      if (refresh && _observations.isNotEmpty) {
        _refreshing = true;
      } else {
        _loading = true;
      }
    });
    try {
      final page = await widget.observationService.listObservations(
        widget.cropCycleId,
        limit: _pageSize,
        offset: 0,
      );
      if (!_accept(serial)) return;
      final ids = <int>{};
      setState(() {
        _observations
          ..clear()
          ..addAll(page.where((item) => ids.add(item.id)));
        _nextOffset = page.length;
        _hasMore = page.length == _pageSize && page.isNotEmpty;
        _loading = false;
        _refreshing = false;
        _firstPageActive = false;
        _parentUnavailable = false;
        if (_inspectionMessage != null) {
          _inspectionMessage = 'The timeline was refreshed. Review it before trying to save the observation again.';
        }
      });
      await _runDeferredRefresh();
    } on CropObservationException catch (error) {
      if (!_accept(serial)) return;
      if (_terminal(error.type)) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _loading = false;
        _refreshing = false;
        _firstPageActive = false;
        if (error.type == CropObservationFailureType.parentNotFound) {
          _observations.clear();
          _parentUnavailable = true;
          _initialError = 'This crop cycle is unavailable.';
        } else if (_observations.isEmpty) {
          _initialError = error.message;
        } else {
          _refreshError = error.message;
        }
      });
      await _runDeferredRefresh();
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _firstPageActive = false;
        const message = 'Unable to load observations. Please try again.';
        if (_observations.isEmpty) {
          _initialError = message;
        } else {
          _refreshError = message;
        }
      });
      await _runDeferredRefresh();
    }
  }

  Future<void> _runDeferredRefresh() async {
    if (!_refreshAfterFirstPage || !mounted || !_sessionIsCurrent) return;
    _refreshAfterFirstPage = false;
    await _loadFirstPage(refresh: true);
    _completeDeferredRefresh();
  }

  void _completeDeferredRefresh() {
    final completer = _deferredRefresh;
    _deferredRefresh = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> _loadMore() async {
    if (_loadingMore ||
        _firstPageActive ||
        !_hasMore ||
        !_sessionIsCurrent ||
        _routeInvalidating) {
      return;
    }
    final serial = _requestSerial;
    final offset = _nextOffset;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final page = await widget.observationService.listObservations(
        widget.cropCycleId,
        limit: _pageSize,
        offset: offset,
      );
      if (!_accept(serial)) return;
      final ids = _observations.map((item) => item.id).toSet();
      setState(() {
        for (final observation in page) {
          if (ids.add(observation.id)) _observations.add(observation);
        }
        _nextOffset = offset + page.length;
        _hasMore = page.length == _pageSize && page.isNotEmpty;
        _loadingMore = false;
      });
    } on CropObservationException catch (error) {
      if (!_accept(serial)) return;
      if (_terminal(error.type)) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _loadingMore = false;
        _loadMoreError = error.message;
      });
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = 'Unable to load more observations. Please try again.';
      });
    }
  }

  Future<void> _addObservation() async {
    if (!_sessionIsCurrent || _routeInvalidating || _parentUnavailable) return;
    final result = await Navigator.of(context).push<AddCropObservationResult>(
      MaterialPageRoute(
        builder: (_) => AddCropObservationScreen(
          cropCycleId: widget.cropCycleId,
          cropLabel: _parentLabel,
          observationService: widget.observationService,
          session: widget.session,
        ),
      ),
    );
    if (!mounted || result == null || !_sessionIsCurrent) return;
    setState(() {
      _inspectionMessage = result.outcome == AddCropObservationOutcome.uncertain
          ? 'The observation may have been saved. Inspect the refreshed timeline before trying again.'
          : 'Observation saved. Refreshing the authoritative timeline.';
    });
    await _loadFirstPage(refresh: true);
  }

  Future<void> _openDetails(CropObservation observation) async {
    if (!_sessionIsCurrent || _routeInvalidating) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CropObservationDetailsScreen(
          cropCycleId: widget.cropCycleId,
          observationId: observation.id,
          cropLabel: _parentLabel,
          observationService: widget.observationService,
          session: widget.session,
        ),
      ),
    );
  }

  bool _terminal(CropObservationFailureType type) =>
      type == CropObservationFailureType.unauthorized ||
      type == CropObservationFailureType.staleSession;

  String get _parentLabel {
    final label = widget.cropLabel?.trim();
    return label == null || label.isEmpty
        ? 'Crop Cycle #${widget.cropCycleId}'
        : '$label (Crop Cycle #${widget.cropCycleId})';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Crop Observations'),
      actions: [
        IconButton(
          key: const Key('observations-refresh'),
          tooltip: 'Refresh observations',
          onPressed: _firstPageActive || _parentUnavailable
              ? null
              : () => _loadFirstPage(refresh: true),
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    floatingActionButton: _parentUnavailable
        ? null
        : FloatingActionButton.extended(
            key: const Key('add-observation-button'),
            onPressed: _addObservation,
            icon: const Icon(Icons.add),
            label: const Text('Add Observation'),
          ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: _body(),
        ),
      ),
    ),
  );

  Widget _body() {
    if (_loading && _observations.isEmpty) {
      return const Center(
        child: Column(
          key: Key('observations-loading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Loading crop observations...'),
          ],
        ),
      );
    }
    if (_parentUnavailable) {
      return _StateMessage(
        key: const Key('observations-parent-unavailable'),
        message: _initialError ?? 'This crop cycle is unavailable.',
        actionLabel: 'Return to Crop Cycle',
        onAction: () => Navigator.of(context).pop(),
      );
    }
    if (_initialError != null && _observations.isEmpty) {
      return _StateMessage(
        key: const Key('observations-error'),
        message: _initialError!,
        actionLabel: 'Retry',
        onAction: _loadFirstPage,
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadFirstPage(refresh: true),
      child: ListView(
        key: const Key('observations-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 104),
        children: [
          Text(_parentLabel, style: Theme.of(context).textTheme.titleMedium),
          if (_refreshing) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(key: Key('observations-refreshing')),
          ],
          if (_inspectionMessage != null) ...[
            const SizedBox(height: 12),
            _Notice(message: _inspectionMessage!),
          ],
          if (_refreshError != null) ...[
            const SizedBox(height: 12),
            _InlineError(
              message: _refreshError!,
              onRetry: () => _loadFirstPage(refresh: true),
            ),
          ],
          const SizedBox(height: 12),
          if (_observations.isEmpty)
            Card(
              key: const Key('observations-empty'),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Icon(Icons.notes_outlined, size: 48),
                    const SizedBox(height: 12),
                    const Text('No observations recorded yet.'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('empty-add-observation-button'),
                      onPressed: _addObservation,
                      icon: const Icon(Icons.add),
                      label: const Text('Add Observation'),
                    ),
                  ],
                ),
              ),
            )
          else
            for (final observation in _observations) ...[
              _ObservationCard(
                observation: observation,
                onOpen: () => _openDetails(observation),
              ),
              const SizedBox(height: 10),
            ],
          if (_loadMoreError != null) ...[
            _InlineError(message: _loadMoreError!, onRetry: _loadMore),
            const SizedBox(height: 12),
          ],
          if (_hasMore || _loadingMore)
            OutlinedButton.icon(
              key: const Key('observations-load-more'),
              onPressed: _loadingMore ? null : _loadMore,
              icon: _loadingMore
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.expand_more),
              label: Text(_loadingMore ? 'Loading...' : 'Load More'),
            ),
        ],
      ),
    );
  }
}

class _ObservationCard extends StatelessWidget {
  const _ObservationCard({required this.observation, required this.onOpen});
  final CropObservation observation;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('observation-${observation.id}'),
    child: InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  _formatDate(observation.observationDate),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Chip(
                  label: Text(
                    cropObservationCategoryLabel(observation.category),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              observation.notes,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Text('Created (UTC): ${_formatTimestamp(observation.createdAt)}'),
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('View Details'),
                SizedBox(width: 4),
                Icon(Icons.chevron_right),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _StateMessage extends StatelessWidget {
  const _StateMessage({
    super.key,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.all(24),
    children: [
      const SizedBox(height: 100),
      const Icon(Icons.cloud_off_outlined, size: 52),
      const SizedBox(height: 16),
      Text(message, textAlign: TextAlign.center),
      const SizedBox(height: 20),
      FilledButton(onPressed: onAction, child: Text(actionLabel)),
    ],
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Material(
    key: const Key('observations-inspection-message'),
    color: Theme.of(context).colorScheme.secondaryContainer,
    borderRadius: BorderRadius.circular(12),
    child: Padding(padding: const EdgeInsets.all(16), child: Text(message)),
  );
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.errorContainer,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _formatTimestamp(DateTime value) {
  final utc = value.toUtc();
  return '${_formatDate(utc)} '
      '${utc.hour.toString().padLeft(2, '0')}:'
      '${utc.minute.toString().padLeft(2, '0')}:'
      '${utc.second.toString().padLeft(2, '0')}';
}
```

### `mobile/lib/features/crops/presentation/add_crop_observation_screen.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/add_crop_observation_screen.dart -->
```dart
import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_observation.dart';
import 'crop_observation_labels.dart';

enum AddCropObservationOutcome { confirmed, uncertain }

class AddCropObservationResult {
  const AddCropObservationResult._(this.outcome, this.observation);

  const AddCropObservationResult.confirmed(CropObservation observation)
    : this._(AddCropObservationOutcome.confirmed, observation);

  const AddCropObservationResult.uncertain()
    : this._(AddCropObservationOutcome.uncertain, null);

  final AddCropObservationOutcome outcome;
  final CropObservation? observation;
}

class AddCropObservationScreen extends StatefulWidget {
  const AddCropObservationScreen({
    super.key,
    required this.cropCycleId,
    required this.cropLabel,
    required this.observationService,
    required this.session,
  });

  final int cropCycleId;
  final String cropLabel;
  final CropObservationService observationService;
  final AuthSession session;

  @override
  State<AddCropObservationScreen> createState() =>
      _AddCropObservationScreenState();
}

class _AddCropObservationScreenState extends State<AddCropObservationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _date = TextEditingController();
  final _notes = TextEditingController();
  late final int _sessionGeneration;
  CropObservationCategory? _category;
  bool _submitting = false;
  bool _requiresInspection = false;
  bool _routeInvalidating = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    if (!_sessionIsCurrent) _invalidateProtectedRoute();
  }

  @override
  void dispose() {
    widget.session.removeListener(_sessionChanged);
    _date.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool get _sessionIsCurrent =>
      widget.session.isCurrentGeneration(_sessionGeneration);

  void _sessionChanged() {
    if (!_sessionIsCurrent) _invalidateProtectedRoute();
  }

  void _invalidateProtectedRoute() {
    if (_routeInvalidating) return;
    _routeInvalidating = true;
    if (mounted) {
      setState(() {
        _submitting = false;
        _submitError = null;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      }
    });
  }

  Future<void> _pickDate() async {
    final parsed = _parseDate(_date.text) ?? DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: parsed,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected != null && mounted && !_submitting && !_requiresInspection) {
      setState(() => _date.text = _formatDate(selected));
    }
  }

  Future<void> _submit() async {
    if (_submitting ||
        _requiresInspection ||
        _routeInvalidating ||
        !_sessionIsCurrent) {
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final date = _parseDate(_date.text)!;
    final category = _category!;
    final notes = _notes.text.trim();
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final observation = await widget.observationService.createObservation(
        widget.cropCycleId,
        CropObservationCreate(
          observationDate: date,
          category: category,
          notes: notes,
        ),
      );
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      Navigator.of(context)
          .pop(AddCropObservationResult.confirmed(observation));
    } on CropObservationException catch (error) {
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      if (error.type == CropObservationFailureType.unauthorized ||
          error.type == CropObservationFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _submitting = false;
        _requiresInspection =
            error.type == CropObservationFailureType.ambiguousCreation;
        _submitError = error.message;
      });
    } on Object {
      if (!mounted || !_sessionIsCurrent || _routeInvalidating) return;
      setState(() {
        _submitting = false;
        _requiresInspection = true;
        _submitError = 'The observation may have been saved. Review the observation list before trying again.';
      });
    }
  }

  void _cancel() {
    if (!_submitting && !_requiresInspection) Navigator.of(context).pop();
  }

  void _returnForInspection() {
    if (!_submitting && _requiresInspection) {
      Navigator.of(context).pop(const AddCropObservationResult.uncertain());
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting && !_requiresInspection,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Add Observation'),
        actions: [
          TextButton(
            key: const Key('cancel-add-observation-button'),
            onPressed: _submitting || _requiresInspection ? null : _cancel,
            child: const Text('Cancel'),
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            key: const Key('add-observation-form'),
            padding: const EdgeInsets.all(24),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InputDecorator(
                        key: const Key('observation-parent-read-only'),
                        decoration: const InputDecoration(
                          labelText: 'Crop Cycle',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.spa_outlined),
                        ),
                        child: Text(
                          widget.cropLabel,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('observation-date-field'),
                        controller: _date,
                        enabled: !_submitting && !_requiresInspection,
                        keyboardType: TextInputType.datetime,
                        textInputAction: TextInputAction.next,
                        validator: _dateValidator,
                        decoration: InputDecoration(
                          labelText: 'Observation date *',
                          hintText: 'YYYY-MM-DD',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: 'Choose observation date',
                            onPressed: _submitting || _requiresInspection
                                ? null
                                : _pickDate,
                            icon: const Icon(Icons.calendar_month_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<CropObservationCategory>(
                        key: const Key('observation-category-field'),
                        isExpanded: true,
                        initialValue: _category,
                        decoration: const InputDecoration(
                          labelText: 'Category *',
                          border: OutlineInputBorder(),
                        ),
                        items: CropObservationCategory.values
                            .map(
                              (value) => DropdownMenuItem(
                                value: value,
                                child: Text(
                                  cropObservationCategoryLabel(value),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        validator: (value) =>
                            value == null ? 'Select a category.' : null,
                        onChanged: _submitting || _requiresInspection
                            ? null
                            : (value) => setState(() => _category = value),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('observation-notes-field'),
                        controller: _notes,
                        enabled: !_submitting && !_requiresInspection,
                        minLines: 5,
                        maxLines: 12,
                        validator: _notesValidator,
                        decoration: const InputDecoration(
                          labelText: 'Notes *',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                          helperText: 'Up to 10,000 characters',
                        ),
                      ),
                      if (_submitError != null) ...[
                        const SizedBox(height: 16),
                        Material(
                          key: const Key('add-observation-submit-error'),
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(_submitError!),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (_requiresInspection)
                        FilledButton.icon(
                          key: const Key('inspect-observations-button'),
                          onPressed: _returnForInspection,
                          icon: const Icon(Icons.manage_search_outlined),
                          label: const Text('Inspect Observations'),
                        )
                      else
                        FilledButton.icon(
                          key: const Key('save-observation-button'),
                          onPressed: _submitting ? null : _submit,
                          icon: _submitting
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                          label: Text(
                            _submitting ? 'Saving...' : 'Save Observation',
                          ),
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        key: const Key('cancel-add-observation-bottom-button'),
                        onPressed: _submitting || _requiresInspection
                            ? null
                            : _cancel,
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String? _dateValidator(String? value) {
  if (value == null || value.trim().isEmpty) {
    return 'Enter an observation date.';
  }
  if (_parseDate(value) == null) {
    return 'Use a valid date in YYYY-MM-DD format.';
  }
  return null;
}

String? _notesValidator(String? value) {
  final notes = value?.trim() ?? '';
  if (notes.isEmpty) return 'Enter observation notes.';
  if (notes.runes.length > 10000) {
    return 'Notes must be 10,000 characters or fewer.';
  }
  return null;
}

DateTime? _parseDate(String value) {
  final match = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$')
      .firstMatch(value.trim());
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1 || year > 9999) return null;
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
```

### `mobile/lib/features/crops/presentation/crop_observation_details_screen.dart`

<!-- SOURCE:mobile/lib/features/crops/presentation/crop_observation_details_screen.dart -->
```dart
import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_observation.dart';
import 'crop_observation_labels.dart';

class CropObservationDetailsScreen extends StatefulWidget {
  const CropObservationDetailsScreen({
    super.key,
    required this.cropCycleId,
    required this.observationId,
    required this.cropLabel,
    required this.observationService,
    required this.session,
  });

  final int cropCycleId;
  final int observationId;
  final String cropLabel;
  final CropObservationService observationService;
  final AuthSession session;

  @override
  State<CropObservationDetailsScreen> createState() =>
      _CropObservationDetailsScreenState();
}

class _CropObservationDetailsScreenState
    extends State<CropObservationDetailsScreen> {
  late final int _sessionGeneration;
  int _requestSerial = 0;
  CropObservation? _observation;
  bool _loading = true;
  bool _refreshing = false;
  bool _routeInvalidating = false;
  bool _unavailable = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    if (widget.cropCycleId <= 0 || widget.observationId <= 0) {
      _loading = false;
      _unavailable = true;
      _error = 'This observation is unavailable.';
    } else if (!_sessionIsCurrent) {
      _invalidateProtectedRoute();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _requestSerial += 1;
    widget.session.removeListener(_sessionChanged);
    super.dispose();
  }

  bool get _sessionIsCurrent =>
      widget.session.isCurrentGeneration(_sessionGeneration);

  bool _accept(int serial) =>
      mounted &&
      serial == _requestSerial &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  void _sessionChanged() {
    if (!_sessionIsCurrent) _invalidateProtectedRoute();
  }

  void _invalidateProtectedRoute() {
    if (_routeInvalidating) return;
    _routeInvalidating = true;
    _requestSerial += 1;
    if (mounted) {
      setState(() {
        _observation = null;
        _loading = true;
        _refreshing = false;
        _error = null;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(
          context,
          rootNavigator: true,
        ).popUntil((route) => route.isFirst);
      }
    });
  }

  Future<void> _load() async {
    if (_routeInvalidating || !_sessionIsCurrent) return;
    final serial = ++_requestSerial;
    setState(() {
      _error = null;
      if (_observation == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
    });
    try {
      final observation = await widget.observationService.getObservation(
        widget.cropCycleId,
        widget.observationId,
      );
      if (!_accept(serial)) return;
      setState(() {
        _observation = observation;
        _loading = false;
        _refreshing = false;
        _unavailable = false;
      });
    } on CropObservationException catch (error) {
      if (!_accept(serial)) return;
      if (error.type == CropObservationFailureType.unauthorized ||
          error.type == CropObservationFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _loading = false;
        _refreshing = false;
        if (error.type == CropObservationFailureType.observationNotFound ||
            error.type == CropObservationFailureType.parentNotFound) {
          _observation = null;
          _unavailable = true;
          _error = 'This observation is unavailable.';
        } else {
          _error = error.message;
        }
      });
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = 'Unable to load this observation. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Observation Details'),
      actions: [
        IconButton(
          key: const Key('observation-details-refresh'),
          tooltip: 'Refresh observation details',
          onPressed: _refreshing ? null : _load,
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _body(),
        ),
      ),
    ),
  );

  Widget _body() {
    if (_loading && _observation == null) {
      return const Center(
        child: Column(
          key: Key('observation-details-loading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Loading observation details...'),
          ],
        ),
      );
    }
    if (_observation == null) {
      return ListView(
        key: Key(
          _unavailable
              ? 'observation-details-unavailable'
              : 'observation-details-error',
        ),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 100),
          Icon(
            _unavailable
                ? Icons.hide_source_outlined
                : Icons.cloud_off_outlined,
            size: 52,
          ),
          const SizedBox(height: 16),
          Text(
            _error ?? 'Unable to load this observation.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          if (_unavailable)
            FilledButton.icon(
              key: const Key('return-to-observations-button'),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Return to Observations'),
            )
          else
            FilledButton.icon(
              key: const Key('observation-details-retry'),
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
        ],
      );
    }
    final observation = _observation!;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const Key('observation-details-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        children: [
          if (_refreshing) const LinearProgressIndicator(),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Material(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_error!),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _Section(
            title: 'Observation',
            children: [
              _Detail(
                label: 'Category',
                value: cropObservationCategoryLabel(observation.category),
              ),
              _Detail(
                label: 'Observation date',
                value: _formatDate(observation.observationDate),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _Section(
            title: 'Complete notes',
            children: [_Detail(label: 'Notes', value: observation.notes)],
          ),
          const SizedBox(height: 12),
          _Section(
            title: 'Record information',
            children: [
              _Detail(label: 'Parent Crop Cycle', value: widget.cropLabel),
              _Detail(label: 'Observation ID', value: '${observation.id}'),
              _Detail(
                label: 'Created (UTC)',
                value: _formatTimestamp(observation.createdAt),
              ),
              _Detail(
                label: 'Last updated (UTC)',
                value: _formatTimestamp(observation.updatedAt),
              ),
            ],
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            key: const Key('observation-details-back'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Return to Observations'),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 3),
        SelectableText(value),
      ],
    ),
  );
}

String _formatDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _formatTimestamp(DateTime value) {
  final utc = value.toUtc();
  return '${_formatDate(utc)} '
      '${utc.hour.toString().padLeft(2, '0')}:'
      '${utc.minute.toString().padLeft(2, '0')}:'
      '${utc.second.toString().padLeft(2, '0')}';
}
```

### `mobile/test/crop_observation_service_test.dart`

<!-- SOURCE:mobile/test/crop_observation_service_test.dart -->
```dart
import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:agrocrew/features/auth/data/auth_service.dart';
import 'package:agrocrew/features/auth/data/auth_session.dart';
import 'package:agrocrew/features/auth/data/auth_token_store.dart';
import 'package:agrocrew/features/auth/data/models/login_response.dart';
import 'package:agrocrew/features/auth/data/models/user_profile.dart';
import 'package:agrocrew/features/crops/data/crop_observation_service.dart';
import 'package:agrocrew/features/crops/data/models/crop_observation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('URL, request, and success contracts', () {
    test(
      'create uses the nested URL, bearer header, and exact payload',
      () async {
        var calls = 0;
        final fixture = await _fixture((request) async {
          calls += 1;
          expect(request.method, 'POST');
          expect(request.url.path, '/api/v1/crops/12/observations');
          expect(request.url.query, isEmpty);
          expect(request.headers['authorization'], 'Bearer access-a');
          expect(request.headers['content-type'], 'application/json');
          expect(jsonDecode(request.body), {
            'observation_date': '2026-11-27',
            'category': 'growth',
            'notes': 'New leaves appeared. 🌱',
          });
          expect(request.url.toString(), isNot(contains('access-a')));
          return http.Response(jsonEncode(_observationJson(41)), 201);
        });

        final observation = await fixture.service.createObservation(
          12,
          _create(notes: '  New leaves appeared. 🌱  '),
        );

        expect(observation.id, 41);
        expect(observation.cropCycleId, 12);
        expect(calls, 1);
      },
    );

    test('list uses exact defaults and preserves authoritative page', () async {
      final fixture = await _fixture((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/crops/12/observations');
        expect(request.url.queryParameters, {'limit': '100', 'offset': '0'});
        expect(request.headers['authorization'], 'Bearer access-a');
        expect(request.url.toString(), isNot(contains('access-a')));
        return http.Response(
          jsonEncode([_observationJson(2), _observationJson(1)]),
          200,
        );
      });

      final observations = await fixture.service.listObservations(12);
      expect(observations.map((item) => item.id), [2, 1]);
      expect(() => observations.add(_observation(3)), throwsUnsupportedError);
    });

    test(
      'list encodes explicit pagination and accepts an empty page',
      () async {
        final fixture = await _fixture((request) async {
          expect(request.url.queryParameters, {'limit': '20', 'offset': '40'});
          return http.Response('[]', 200);
        });
        expect(
          await fixture.service.listObservations(12, limit: 20, offset: 40),
          isEmpty,
        );
      },
    );

    test(
      'list preserves duplicate IDs for future presentation deduplication',
      () async {
        final fixture = await _fixture(
          (_) async => http.Response(
            jsonEncode([_observationJson(5), _observationJson(5)]),
            200,
          ),
        );
        final result = await fixture.service.listObservations(12);
        expect(result.map((item) => item.id), [5, 5]);
      },
    );

    test(
      'detail uses exact nested URL and validates returned identity',
      () async {
        final fixture = await _fixture((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/api/v1/crops/12/observations/41');
          expect(request.url.query, isEmpty);
          return http.Response(jsonEncode(_observationJson(41)), 200);
        });
        final observation = await fixture.service.getObservation(12, 41);
        expect(observation.id, 41);
        expect(observation.cropCycleId, 12);
      },
    );
  });

  group('local validation does not dispatch', () {
    test('rejects invalid parent and observation IDs', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{}', 500);
      });
      for (final id in [0, -1]) {
        await expectLater(
          fixture.service.listObservations(id),
          _failure(CropObservationFailureType.validation),
        );
        await expectLater(
          fixture.service.createObservation(id, _create()),
          _failure(CropObservationFailureType.validation),
        );
        await expectLater(
          fixture.service.getObservation(12, id),
          _failure(CropObservationFailureType.validation),
        );
      }
      expect(calls, 0);
    });

    test('rejects invalid pagination bounds', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('[]', 200);
      });
      for (final values in [(0, 0), (101, 0), (20, -1)]) {
        await expectLater(
          fixture.service.listObservations(
            12,
            limit: values.$1,
            offset: values.$2,
          ),
          _failure(CropObservationFailureType.validation),
        );
      }
      expect(calls, 0);
    });

    test('rejects invalid create data before authentication or HTTP', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('{}', 500);
        }),
      );
      final service = CropObservationService(
        apiClient: client,
        session: AuthSession(tokenStore: MemoryAuthTokenStore()),
        authService: AuthService(client),
      );
      await expectLater(
        service.createObservation(12, _create(notes: '   ')),
        _failure(CropObservationFailureType.validation),
      );
      await expectLater(
        service.createObservation(12, _create(notes: '🌱' * 10001)),
        _failure(CropObservationFailureType.validation),
      );
      expect(calls, 0);
    });
  });

  group('authoritative response validation', () {
    test('list rejects a non-array and mixed invalid entries', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return calls == 1
            ? http.Response(jsonEncode({'items': []}), 200)
            : http.Response(
                jsonEncode([
                  _observationJson(1),
                  {'id': 2},
                ]),
                200,
              );
      });
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.invalidResponse),
      );
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.invalidResponse),
      );
    });

    test(
      'list rejects malformed JSON, wrong parents, and oversized pages',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return switch (calls) {
            1 => http.Response('not-json', 200),
            2 => http.Response(
              jsonEncode([_observationJson(1, cropCycleId: 99)]),
              200,
            ),
            _ => http.Response(
              jsonEncode([_observationJson(1), _observationJson(2)]),
              200,
            ),
          };
        });
        for (var index = 0; index < 2; index += 1) {
          await expectLater(
            fixture.service.listObservations(12),
            _failure(CropObservationFailureType.invalidResponse),
          );
        }
        await expectLater(
          fixture.service.listObservations(12, limit: 1),
          _failure(CropObservationFailureType.invalidResponse),
        );
      },
    );

    test('detail rejects wrong observation and parent identities', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response(
          jsonEncode(
            calls == 1
                ? _observationJson(42)
                : _observationJson(41, cropCycleId: 99),
          ),
          200,
        );
      });
      for (var index = 0; index < 2; index += 1) {
        await expectLater(
          fixture.service.getObservation(12, 41),
          _failure(CropObservationFailureType.invalidResponse),
        );
      }
    });

    test('detail rejects missing fields and unexpected types', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        final json = _observationJson(41);
        if (calls == 1) {
          json.remove('created_at');
        } else {
          json['id'] = '41';
        }
        return http.Response(jsonEncode(json), 200);
      });
      for (var index = 0; index < 2; index += 1) {
        await expectLater(
          fixture.service.getObservation(12, 41),
          _failure(CropObservationFailureType.invalidResponse),
        );
      }
    });

    test('GET unexpected success status is invalid response', () async {
      final fixture = await _fixture(
        (_) async => http.Response(jsonEncode(_observationJson(41)), 206),
      );
      await expectLater(
        fixture.service.getObservation(12, 41),
        _failure(CropObservationFailureType.invalidResponse),
      );
    });
  });

  group('authentication and GET retry', () {
    test('missing session fails before dispatch', () async {
      var calls = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          calls += 1;
          return http.Response('[]', 200);
        }),
      );
      final service = CropObservationService(
        apiClient: client,
        session: AuthSession(tokenStore: MemoryAuthTokenStore()),
        authService: AuthService(client),
      );
      await expectLater(
        service.listObservations(12),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect(calls, 0);
    });

    test('expired access refreshes before create and sends one POST', () async {
      var postCalls = 0;
      final now = DateTime.utc(2026, 11, 28, 12);
      final fixture = await _fixture(
        (request) async {
          if (request.url.path.endsWith('/refresh')) return _refreshResponse();
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-b');
          return http.Response(jsonEncode(_observationJson(41)), 201);
        },
        now: now,
        accessLifetime: const Duration(seconds: 1),
      );
      await fixture.service.createObservation(12, _create());
      expect(postCalls, 1);
    });

    test('list GET 401 refreshes once and retries with new token', () async {
      var getCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        getCalls += 1;
        if (getCalls == 1) return http.Response('not-json', 401);
        expect(request.headers['authorization'], 'Bearer access-b');
        return http.Response('[]', 200);
      });
      await fixture.service.listObservations(12);
      expect((getCalls, refreshCalls), (2, 1));
    });

    test('detail GET applies the same one-time refresh policy', () async {
      var getCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        getCalls += 1;
        if (getCalls == 1) return http.Response('{}', 401);
        return http.Response(jsonEncode(_observationJson(41)), 200);
      });
      expect((await fixture.service.getObservation(12, 41)).id, 41);
      expect(getCalls, 2);
    });

    test('second GET 401 is terminal without a retry loop', () async {
      var getCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        getCalls += 1;
        return http.Response('{}', 401);
      });
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect((getCalls, refreshCalls), (2, 1));
    });

    test('POST 401 is terminal and never refreshed or replayed', () async {
      var postCalls = 0;
      var refreshCalls = 0;
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCalls += 1;
          return _refreshResponse();
        }
        postCalls += 1;
        return http.Response('not-json', 401);
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _failure(CropObservationFailureType.unauthorized),
      );
      expect((postCalls, refreshCalls), (1, 0));
    });
  });

  group('status and sanitized failure mapping', () {
    test('maps parent and observation 404 separately', () async {
      final fixture = await _fixture(
        (_) async => http.Response('{"detail":"private owner data"}', 404),
      );
      await expectLater(
        fixture.service.listObservations(12),
        _failure(CropObservationFailureType.parentNotFound),
      );
      await expectLater(
        fixture.service.getObservation(12, 41),
        _failure(CropObservationFailureType.observationNotFound),
      );
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _failure(CropObservationFailureType.parentNotFound),
      );
    });

    test('HTTP 422 is a definite validation rejection', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response('{"detail":"secret raw input"}', 422);
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        throwsA(
          isA<CropObservationException>()
              .having(
                (error) => error.type,
                'type',
                CropObservationFailureType.validation,
              )
              .having(
                (error) => error.message,
                'message',
                isNot(contains('secret')),
              ),
        ),
      );
      expect(calls, 1);
    });

    test(
      'GET network, timeout, and server errors remain read failures',
      () async {
        final network = await _fixture(
          (request) async => throw http.ClientException('private', request.url),
        );
        await expectLater(
          network.service.listObservations(12),
          _failure(CropObservationFailureType.network),
        );

        final timeout = await _fixture(
          (_) async => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 1),
        );
        await expectLater(
          timeout.service.listObservations(12),
          _failure(CropObservationFailureType.timeout),
        );

        final server = await _fixture(
          (_) async => http.Response('{"detail":"SQL secret"}', 500),
        );
        await expectLater(
          server.service.listObservations(12),
          throwsA(
            isA<CropObservationException>()
                .having(
                  (error) => error.type,
                  'type',
                  CropObservationFailureType.server,
                )
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('secret')),
                ),
          ),
        );
      },
    );
  });

  group('create uncertainty and one-shot dispatch', () {
    test('success dispatches exactly one POST', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return http.Response(jsonEncode(_observationJson(41)), 201);
      });
      await fixture.service.createObservation(12, _create());
      expect(calls, 1);
    });

    for (final status in [200, 202, 500, 503]) {
      test('HTTP $status is ambiguous and sent once', () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          return http.Response(jsonEncode(_observationJson(41)), status);
        });
        await expectLater(
          fixture.service.createObservation(12, _create()),
          _ambiguousFailure(),
        );
        expect(calls, 1);
      });
    }

    test('malformed 201 and wrong parent are ambiguous', () async {
      var calls = 0;
      final fixture = await _fixture((_) async {
        calls += 1;
        return calls == 1
            ? http.Response('not-json', 201)
            : http.Response(
                jsonEncode(_observationJson(41, cropCycleId: 99)),
                201,
              );
      });
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      await expectLater(
        fixture.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(calls, 2);
    });

    test('network failure and timeout after dispatch are ambiguous', () async {
      var networkCalls = 0;
      final network = await _fixture((request) async {
        networkCalls += 1;
        throw http.ClientException('JWT secret transport', request.url);
      });
      await expectLater(
        network.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(networkCalls, 1);

      var timeoutCalls = 0;
      final timeout = await _fixture((_) {
        timeoutCalls += 1;
        return Completer<http.Response>().future;
      }, timeout: const Duration(milliseconds: 1));
      await expectLater(
        timeout.service.createObservation(12, _create()),
        _ambiguousFailure(),
      );
      expect(timeoutCalls, 1);
    });

    test(
      'unexpected non-ApiException after dispatch is normalized and ambiguous',
      () async {
        var calls = 0;
        final fixture = await _fixture((_) async {
          calls += 1;
          throw StateError('raw transport secret');
        });

        await expectLater(
          fixture.service.createObservation(12, _create()),
          _ambiguousFailure(),
        );
        expect(calls, 1);
      },
    );
  });

  group('session generation safety', () {
    test('logout during list discards delayed success', () async {
      final response = Completer<http.Response>();
      final started = Completer<void>();
      final fixture = await _fixture((request) {
        if (request.url.path.endsWith('/logout')) {
          return Future.value(http.Response('', 204));
        }
        started.complete();
        return response.future;
      });
      final pending = fixture.service.listObservations(12);
      final expectation = expectLater(
        pending,
        _failure(CropObservationFailureType.staleSession),
      );
      await started.future;
      await fixture.session.logout(fixture.authService);
      response.complete(http.Response('[]', 200));
      await expectation;
    });

    test(
      'account replacement during detail discards delayed response',
      () async {
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.getObservation(12, 41);
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('new-access'),
          _profile(99),
        );
        response.complete(http.Response(jsonEncode(_observationJson(41)), 200));
        await expectation;
      },
    );

    for (final outcome in ['success', 'failure']) {
      test('logout during create discards delayed $outcome', () async {
        var postCalls = 0;
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          if (request.url.path.endsWith('/logout')) {
            return Future.value(http.Response('', 204));
          }
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.createObservation(12, _create());
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.logout(fixture.authService);
        if (outcome == 'success') {
          response.complete(
            http.Response(jsonEncode(_observationJson(41)), 201),
          );
        } else {
          response.completeError(http.ClientException('private failure'));
        }
        await expectation;
        expect(postCalls, 1);
      });
    }

    test(
      'account replacement during create never dispatches new credentials',
      () async {
        var postCalls = 0;
        final response = Completer<http.Response>();
        final started = Completer<void>();
        final fixture = await _fixture((request) {
          postCalls += 1;
          expect(request.headers['authorization'], 'Bearer access-a');
          started.complete();
          return response.future;
        });
        final pending = fixture.service.createObservation(12, _create());
        final expectation = expectLater(
          pending,
          _failure(CropObservationFailureType.staleSession),
        );
        await started.future;
        await fixture.session.establishVerified(
          _tokens('replacement-access'),
          _profile(99),
        );
        response.complete(http.Response(jsonEncode(_observationJson(41)), 201));
        await expectation;
        expect(postCalls, 1);
      },
    );

    test('account replacement before GET refresh prevents replay', () async {
      var getCalls = 0;
      final first = Completer<http.Response>();
      final started = Completer<void>();
      final fixture = await _fixture((request) async {
        if (request.url.path.endsWith('/refresh')) return _refreshResponse();
        getCalls += 1;
        started.complete();
        return first.future;
      });
      final pending = fixture.service.listObservations(12);
      final expectation = expectLater(
        pending,
        _failure(CropObservationFailureType.staleSession),
      );
      await started.future;
      await fixture.session.establishVerified(
        _tokens('replacement-access'),
        _profile(99),
      );
      first.complete(http.Response('{}', 401));
      await expectation;
      expect(getCalls, 1);
    });
  });
}

Matcher _failure(CropObservationFailureType type) => throwsA(
  isA<CropObservationException>().having((error) => error.type, 'type', type),
);

Matcher _ambiguousFailure() => throwsA(
  isA<CropObservationException>()
      .having(
        (error) => error.type,
        'type',
        CropObservationFailureType.ambiguousCreation,
      )
      .having(
        (error) => error.message,
        'message',
        contains('may have been saved'),
      )
      .having((error) => error.message, 'message', isNot(contains('secret'))),
);

Future<_Fixture> _fixture(
  MockClientHandler handler, {
  DateTime? now,
  Duration accessLifetime = const Duration(minutes: 30),
  Duration timeout = const Duration(seconds: 1),
}) async {
  final clock = now ?? DateTime.utc(2026, 11, 28, 12);
  final client = ApiClient(client: MockClient(handler), timeout: timeout);
  final authService = AuthService(client, clock: () => clock);
  final session = AuthSession(
    tokenStore: MemoryAuthTokenStore(),
    clock: () => clock,
  );
  await session.establishVerified(
    LoginResponse(
      accessToken: 'access-a',
      refreshToken: 'refresh-a',
      issuedAt: clock,
      expiresIn: accessLifetime,
      refreshExpiresIn: const Duration(days: 7),
    ),
    _profile(7, now: clock),
  );
  return _Fixture(
    service: CropObservationService(
      apiClient: client,
      session: session,
      authService: authService,
    ),
    session: session,
    authService: authService,
  );
}

CropObservationCreate _create({String notes = 'New leaves appeared. 🌱'}) =>
    CropObservationCreate(
      observationDate: DateTime.utc(2026, 11, 27),
      category: CropObservationCategory.growth,
      notes: notes,
    );

Map<String, Object?> _observationJson(int id, {int cropCycleId = 12}) => {
  'id': id,
  'crop_cycle_id': cropCycleId,
  'observation_date': '2026-11-27',
  'category': 'growth',
  'notes': 'New leaves appeared.',
  'created_at': '2026-11-27T14:20:10.123456Z',
  'updated_at': '2026-11-27T14:20:10.123456Z',
};

CropObservation _observation(int id) =>
    CropObservation.fromJson(_observationJson(id));

http.Response _refreshResponse() => http.Response(
  jsonEncode({
    'access_token': 'access-b',
    'refresh_token': 'refresh-b',
    'token_type': 'bearer',
    'expires_in': 1800,
    'refresh_expires_in': 604800,
  }),
  200,
);

LoginResponse _tokens(String access) => LoginResponse(
  accessToken: access,
  refreshToken: 'replacement-refresh',
  issuedAt: DateTime.utc(2026, 11, 28, 12),
  expiresIn: const Duration(minutes: 30),
  refreshExpiresIn: const Duration(days: 7),
);

UserProfile _profile(int id, {DateTime? now}) => UserProfile(
  id: id,
  name: 'Farmer $id',
  email: 'farmer$id@example.com',
  preferredLanguage: 'English',
  isActive: true,
  createdAt: now ?? DateTime.utc(2026, 11, 28, 12),
);

class _Fixture {
  const _Fixture({
    required this.service,
    required this.session,
    required this.authService,
  });

  final CropObservationService service;
  final AuthSession session;
  final AuthService authService;
}
```

### `mobile/test/observation_ui_test_support.dart`

<!-- SOURCE:mobile/test/observation_ui_test_support.dart -->
```dart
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
```

### `mobile/test/crop_observations_screen_test.dart`

<!-- SOURCE:mobile/test/crop_observations_screen_test.dart -->
```dart
import 'dart:async';

import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('authenticated initial loading uses parent and first page', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    var calls = 0;
    final fixture = await observationUiFixture((request) {
      calls += 1;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/crops/12/observations');
      expect(request.url.queryParameters, {'limit': '20', 'offset': '0'});
      expect(request.headers['authorization'], 'Bearer access-ui');
      return response.future;
    });
    await _pump(tester, fixture);
    expect(find.byKey(const Key('observations-loading')), findsOneWidget);
    response.complete(jsonHttpResponse([]));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('No observations recorded yet.'), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
  });

  testWidgets('renders backend order, all labels, notes, and no nulls', (
    tester,
  ) async {
    final categories = [
      'general',
      'growth',
      'irrigation',
      'pest_or_disease_symptom',
      'soil',
      'other',
    ];
    final fixture = await observationUiFixture(
      (_) async => jsonHttpResponse([
        for (var index = 0; index < categories.length; index++)
          observationJson(
            20 - index,
            category: categories[index],
            notes: index == 0 ? 'සිංහල தமிழ் 🌱\nSecond line' : 'Note $index',
          ),
      ]),
    );
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    for (final label in [
      'General',
      'Growth',
      'Irrigation',
      'Pest or Disease Symptoms',
      'Soil',
      'Other',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('සිංහල தமிழ்'), findsOneWidget);
    expect(find.text('null'), findsNothing);
    final cards = tester
        .widgetList<Card>(find.byType(Card))
        .where((card) => card.key is ValueKey<String>)
        .toList();
    expect((cards.first.key! as ValueKey<String>).value, 'observation-20');
    expect((cards.last.key! as ValueKey<String>).value, 'observation-15');
  });

  testWidgets('load more deduplicates overlap and advances by server count', (
    tester,
  ) async {
    final offsets = <String>[];
    final fixture = await observationUiFixture((request) async {
      final offset = request.url.queryParameters['offset']!;
      offsets.add(offset);
      if (offset == '0') {
        return jsonHttpResponse([
          for (var id = 40; id >= 21; id--) observationJson(id),
        ]);
      }
      if (offset == '20') {
        return jsonHttpResponse([
          observationJson(21),
          for (var id = 20; id >= 2; id--) observationJson(id),
        ]);
      }
      expect(offset, '40');
      return jsonHttpResponse([observationJson(1)]);
    });
    await _pump(tester, fixture, size: const Size(900, 3000));
    await tester.pumpAndSettle();
    final loadMore = find.byKey(const Key('observations-load-more'));
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();
    expect(offsets, ['0', '20', '40']);
    expect(find.byKey(const Key('observations-load-more')), findsNothing);
  });

  testWidgets('load more failure preserves list and Retry recovers', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      if (calls == 1) {
        return jsonHttpResponse([
          for (var id = 20; id >= 1; id--) observationJson(id),
        ]);
      }
      if (calls == 2) throw http.ClientException('private');
      return jsonHttpResponse([observationJson(21)]);
    });
    await _pump(tester, fixture, size: const Size(900, 2800));
    await tester.pumpAndSettle();
    final loadMore = find.byKey(const Key('observations-load-more'));
    await tester.scrollUntilVisible(
      loadMore,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<OutlinedButton>(loadMore).onPressed!();
    await tester.pumpAndSettle();
    await tester.fling(
      find.byKey(const Key('observations-content')),
      const Offset(0, 5000),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-20')), findsOneWidget);
    await tester.fling(
      find.byKey(const Key('observations-content')),
      const Offset(0, -5000),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Check your connection'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.text('Retry').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-21')), findsOneWidget);
  });

  testWidgets('refresh failure preserves verified observations and recovers', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      if (calls == 1) return jsonHttpResponse([observationJson(1)]);
      if (calls == 2) return http.Response('{}', 500);
      return jsonHttpResponse([observationJson(2)]);
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observations-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-1')), findsOneWidget);
    expect(find.textContaining('Unable to load observations'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('observation-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-1')), findsNothing);
  });

  testWidgets('parent 404 is unavailable and does not expose backend body', (
    tester,
  ) async {
    final fixture = await observationUiFixture(
      (_) async => http.Response('{"detail":"private"}', 404),
    );
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('observations-parent-unavailable')),
      findsOneWidget,
    );
    expect(find.textContaining('private'), findsNothing);
    expect(find.byKey(const Key('add-observation-button')), findsNothing);
  });

  testWidgets('logout during GET clears and closes protected route', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      return pending.future;
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await fixture.session.logout(fixture.authService);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    pending.complete(jsonHttpResponse([observationJson(1, notes: 'Old data')]));
    await tester.pumpAndSettle();
    expect(find.text('Old data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account replacement rejects delayed old-account GET', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse([observationJson(1, notes: 'Old account data')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('terminal 401 closes the protected timeline', (tester) async {
    var refreshes = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.url.path == '/api/v1/auth/refresh') refreshes += 1;
      return http.Response('{}', 401);
    });
    await tester.pumpWidget(MaterialApp(home: _Host(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(find.byType(CropObservationsScreen), findsNothing);
    expect(fixture.session.isVerified, isFalse);
  });

  testWidgets('delayed success after disposal is ignored', (tester) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await _pump(tester, fixture);
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    pending.complete(jsonHttpResponse([observationJson(1)]));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.0),
    (const Size(900, 1400), 1.8),
  ]) {
    testWidgets('responsive timeline ${config.$1} scale ${config.$2}', (
      tester,
    ) async {
      final fixture = await observationUiFixture(
        (_) async => jsonHttpResponse([
          observationJson(1, notes: ('தமிழ் සිංහල English 🌾 ' * 20).trim()),
        ]),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('observations-content')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  ObservationUiFixture fixture, {
  Size size = const Size(900, 1400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: CropObservationsScreen(
        cropCycleId: 12,
        cropLabel: 'Tomato',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _Host extends StatelessWidget {
  const _Host({required this.fixture});
  final ObservationUiFixture fixture;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationsScreen(
            cropCycleId: 12,
            observationService: fixture.service,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open'),
    ),
  );
}
```

### `mobile/test/add_crop_observation_screen_test.dart`

<!-- SOURCE:mobile/test/add_crop_observation_screen_test.dart -->
```dart
import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/features/crops/presentation/add_crop_observation_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('parent is read-only and cancel dispatches no POST', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      return http.Response('{}', 500);
    });
    await _pump(tester, fixture);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(
      find.byKey(const Key('observation-parent-read-only')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('cancel-add-observation-button')));
    await tester.pumpAndSettle();
    expect(calls, 0);
  });

  testWidgets('valid future date sends exact body once and typed result', (
    tester,
  ) async {
    var posts = 0;
    Map<String, dynamic>? body;
    final fixture = await observationUiFixture((request) async {
      posts += 1;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/crops/12/observations');
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonHttpResponse(
        observationJson(
          41,
          date: '2099-12-31',
          category: 'pest_or_disease_symptom',
          notes: 'Line one\n  தமிழ் 🌱 line two',
        ),
        status: 201,
      );
    });
    final hostKey = GlobalKey<_ResultHostState>();
    await tester.pumpWidget(
      MaterialApp(
        home: _ResultHost(key: hostKey, fixture: fixture),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _fill(
      tester,
      date: '2099-12-31',
      category: 'Pest or Disease Symptoms',
      notes: '  Line one\n  தமிழ் 🌱 line two  ',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(body, {
      'observation_date': '2099-12-31',
      'category': 'pest_or_disease_symptom',
      'notes': 'Line one\n  தமிழ் 🌱 line two',
    });
    expect(
      hostKey.currentState!.result!.outcome,
      AddCropObservationOutcome.confirmed,
    );
    expect(hostKey.currentState!.result!.observation!.id, 41);
  });

  testWidgets('blank and 10001 code point notes reject without dispatch', (
    tester,
  ) async {
    var posts = 0;
    final fixture = await observationUiFixture((_) async {
      posts += 1;
      return http.Response('{}', 500);
    });
    await _pump(tester, fixture);
    await _fill(tester, date: '2026-11-29', category: 'General', notes: '   ');
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(find.text('Enter observation notes.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('observation-notes-field')),
      '🌱' * 10001,
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(find.textContaining('10,000'), findsWidgets);
    expect(posts, 0);
  });

  testWidgets('10000 Unicode code points are accepted', (tester) async {
    var posts = 0;
    final fixture = await observationUiFixture((request) async {
      posts += 1;
      final notes =
          (jsonDecode(request.body) as Map<String, dynamic>)['notes'] as String;
      expect(notes.runes.length, 10000);
      return jsonHttpResponse(
        observationJson(1, category: 'soil', notes: notes),
        status: 201,
      );
    });
    await _pump(tester, fixture);
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'Soil',
      notes: '🌱' * 10000,
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pumpAndSettle();
    expect(posts, 1);
  });

  for (final status in [401, 404, 422]) {
    testWidgets('HTTP $status is definite and does not replay', (tester) async {
      var posts = 0;
      final fixture = await observationUiFixture((_) async {
        posts += 1;
        return http.Response('{}', status);
      });
      await _pump(tester, fixture);
      await _fill(tester, date: '2026-11-29', category: 'Other', notes: 'Note');
      await tester.tap(find.byKey(const Key('save-observation-button')));
      await tester.pumpAndSettle();
      expect(posts, 1);
      if (status == 401) {
        expect(find.byKey(const Key('inspect-observations-button')), findsNothing);
      } else {
        expect(
          find.byKey(const Key('inspect-observations-button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('save-observation-button')),
          findsOneWidget,
        );
      }
    });
  }

  for (final scenario in ['network', 'timeout', '500', 'bad-201']) {
    testWidgets('$scenario is uncertain, one-shot, and returns typed result', (
      tester,
    ) async {
      var posts = 0;
      final fixture = await observationUiFixture((_) {
        posts += 1;
        return switch (scenario) {
          'network' => Future<http.Response>.error(
            http.ClientException('private'),
          ),
          'timeout' => Completer<http.Response>().future,
          '500' => Future.value(http.Response('{}', 500)),
          _ => Future.value(http.Response('{bad', 201)),
        };
      }, timeout: const Duration(milliseconds: 20));
      final hostKey = GlobalKey<_ResultHostState>();
      await tester.pumpWidget(
        MaterialApp(
          home: _ResultHost(key: hostKey, fixture: fixture),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await _fill(
        tester,
        date: '2026-11-29',
        category: 'Growth',
        notes: 'Note',
      );
      await tester.tap(find.byKey(const Key('save-observation-button')));
        if (scenario == 'timeout') {
        await tester.pump(const Duration(milliseconds: 30));
        }
      await tester.pumpAndSettle();
      expect(posts, 1);
      expect(find.textContaining('may have been saved'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(find.byKey(const Key('save-observation-button')), findsNothing);
      final inspect = find.byKey(const Key('inspect-observations-button'));
      tester.widget<FilledButton>(inspect).onPressed!();
      await tester.pumpAndSettle();
      expect(
        hostKey.currentState!.result!.outcome,
        AddCropObservationOutcome.uncertain,
      );
      expect(posts, 1);
    });
  }

  testWidgets('pending POST disables save and cancel and blocks back', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    var posts = 0;
    final fixture = await observationUiFixture((_) {
      posts += 1;
      return pending.future;
    });
    await _pump(tester, fixture);
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'Irrigation',
      notes: 'Watered',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    expect(posts, 1);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('save-observation-button')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const Key('cancel-add-observation-button')),
          )
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AddCropObservationScreen), findsOneWidget);
    pending.complete(
      jsonHttpResponse(
        observationJson(2, category: 'irrigation', notes: 'Watered'),
        status: 201,
      ),
    );
    await tester.pumpAndSettle();
    expect(posts, 1);
  });

  testWidgets('account replacement during POST closes and ignores success', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(
      MaterialApp(home: _ResultHost(fixture: fixture)),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _fill(
      tester,
      date: '2026-11-29',
      category: 'General',
      notes: 'Old account note',
    );
    await tester.tap(find.byKey(const Key('save-observation-button')));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(AddCropObservationScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(
        observationJson(9, category: 'general', notes: 'Old account note'),
        status: 201,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.8),
  ]) {
    testWidgets('form fits ${config.$1} scale ${config.$2}', (tester) async {
      final fixture = await observationUiFixture(
        (_) async => http.Response('{}', 500),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      expect(find.byKey(const Key('add-observation-form')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _fill(
  WidgetTester tester, {
  required String date,
  required String category,
  required String notes,
}) async {
  await tester.enterText(find.byKey(const Key('observation-date-field')), date);
  await tester.tap(find.byKey(const Key('observation-category-field')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(category).last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('observation-notes-field')),
    notes,
  );
}

Future<void> _pump(
  WidgetTester tester,
  ObservationUiFixture fixture, {
  Size size = const Size(900, 1400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: AddCropObservationScreen(
        cropCycleId: 12,
        cropLabel: 'Tomato (Crop Cycle #12)',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _ResultHost extends StatefulWidget {
  const _ResultHost({super.key, required this.fixture});
  final ObservationUiFixture fixture;
  @override
  State<_ResultHost> createState() => _ResultHostState();
}

class _ResultHostState extends State<_ResultHost> {
  AddCropObservationResult? result;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () async {
        final value = await Navigator.of(context)
            .push<AddCropObservationResult>(
              MaterialPageRoute(
                builder: (_) => AddCropObservationScreen(
                  cropCycleId: 12,
                  cropLabel: 'Tomato (Crop Cycle #12)',
                  observationService: widget.fixture.service,
                  session: widget.fixture.session,
                ),
              ),
            );
        if (mounted) setState(() => result = value);
      },
      child: const Text('Open'),
    ),
  );
}
```

### `mobile/test/crop_observation_details_screen_test.dart`

<!-- SOURCE:mobile/test/crop_observation_details_screen_test.dart -->
```dart
import 'dart:async';

import 'package:agrocrew/features/crops/data/crop_cycle_service.dart';
import 'package:agrocrew/features/crops/presentation/crop_cycle_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observation_details_screen.dart';
import 'package:agrocrew/features/crops/presentation/crop_observations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'observation_ui_test_support.dart';

void main() {
  testWidgets('authoritative GET displays complete notes and UTC metadata', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((request) async {
      calls += 1;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/crops/12/observations/41');
      expect(request.headers['authorization'], 'Bearer access-ui');
      return jsonHttpResponse(
        observationJson(
          41,
          category: 'pest_or_disease_symptom',
          notes: 'Complete தமிழ் සිංහල notes\nwith a second line 🌱',
        ),
      );
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Pest or Disease Symptoms'), findsOneWidget);
    expect(find.textContaining('Complete தமிழ் සිංහල'), findsOneWidget);
    expect(find.text('41'), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(find.text('2026-11-28 10:11:12'), findsOneWidget);
    expect(find.text('2026-11-28 12:13:14'), findsOneWidget);
    expect(find.text('Created (UTC)'), findsOneWidget);
    expect(find.text('Last updated (UTC)'), findsOneWidget);
  });

  testWidgets('refresh issues another GET and replaces details', (
    tester,
  ) async {
    var calls = 0;
    final fixture = await observationUiFixture((_) async {
      calls += 1;
      return jsonHttpResponse(
        observationJson(41, notes: calls == 1 ? 'Initial' : 'Refreshed'),
      );
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('observation-details-refresh')));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Refreshed'), findsOneWidget);
    expect(find.text('Initial'), findsNothing);
  });

  testWidgets('404 unavailable returns to same timeline', (tester) async {
    var detailCalls = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/41')) {
        detailCalls += 1;
        return http.Response('{"detail":"private"}', 404);
      }
      return jsonHttpResponse([observationJson(41)]);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CropObservationsScreen(
          cropCycleId: 12,
          cropLabel: 'Tomato',
          observationService: fixture.service,
          session: fixture.session,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('observation-41')));
    await tester.pumpAndSettle();
    expect(detailCalls, 1);
    expect(find.text('This observation is unavailable.'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.byKey(const Key('return-to-observations-button')));
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('observation-41')), findsOneWidget);
  });

  testWidgets('network Retry recovers without PUT or DELETE', (tester) async {
    var gets = 0;
    var mutations = 0;
    final fixture = await observationUiFixture((request) async {
      if (request.method != 'GET') mutations += 1;
      gets += 1;
      if (gets == 1) throw http.ClientException('private');
      return jsonHttpResponse(observationJson(41, notes: 'Recovered'));
    });
    await _pump(tester, fixture);
    await tester.pumpAndSettle();
    expect(find.textContaining('Check your connection'), findsOneWidget);
    await tester.tap(find.byKey(const Key('observation-details-retry')));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
    expect(gets, 2);
    expect(mutations, 0);
  });

  testWidgets('logout during delayed GET closes protected details', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      return pending.future;
    });
    await tester.pumpWidget(MaterialApp(home: _DetailsHost(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await fixture.session.logout(fixture.authService);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationDetailsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(observationJson(41, notes: 'Old account')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account replacement rejects delayed detail response', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final fixture = await observationUiFixture((_) => pending.future);
    await tester.pumpWidget(MaterialApp(home: _DetailsHost(fixture: fixture)));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await replaceObservationUiAccount(fixture);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationDetailsScreen), findsNothing);
    pending.complete(
      jsonHttpResponse(observationJson(41, notes: 'Old account detail')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old account detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CropCycle Details opens observations with correct parent ID', (
    tester,
  ) async {
    final paths = <String>[];
    final fixture = await observationUiFixture((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/api/v1/crops/12') {
        return jsonHttpResponse({
          'id': 12,
          'farm_id': 4,
          'crop_type': 'Tomato',
          'variety': null,
          'planting_date': '2026-11-01',
          'expected_harvest_date': null,
          'status': 'active',
          'plant_count': null,
          'notes': null,
          'created_at': '2026-11-01T10:00:00Z',
          'updated_at': '2026-11-01T10:00:00Z',
        });
      }
      expect(request.url.path, '/api/v1/crops/12/observations');
      expect(request.url.queryParameters, {'limit': '20', 'offset': '0'});
      return jsonHttpResponse([]);
    });
    final crops = CropCycleService(
      apiClient: fixture.service.apiClient,
      session: fixture.session,
      authService: fixture.authService,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CropCycleDetailsScreen(
          cropCycleService: crops,
          cropObservationService: fixture.service,
          session: fixture.session,
          cropCycleId: 12,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('crop-observations-button'));
    await tester.scrollUntilVisible(
      button,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(CropObservationsScreen), findsOneWidget);
    expect(find.text('Tomato (Crop Cycle #12)'), findsOneWidget);
    expect(paths, ['/api/v1/crops/12', '/api/v1/crops/12/observations']);
  });

  for (final config in [
    (const Size(320, 700), 1.0),
    (const Size(1500, 1000), 1.8),
  ]) {
    testWidgets('details fit ${config.$1} scale ${config.$2}', (tester) async {
      final fixture = await observationUiFixture(
        (_) async => jsonHttpResponse(
          observationJson(41, notes: ('தமிழ் සිංහල English 🌱\n' * 30).trim()),
        ),
      );
      await _pump(tester, fixture, size: config.$1, textScale: config.$2);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('observation-details-content')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  ObservationUiFixture fixture, {
  Size size = const Size(900, 1400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: CropObservationDetailsScreen(
        cropCycleId: 12,
        observationId: 41,
        cropLabel: 'Tomato (Crop Cycle #12)',
        observationService: fixture.service,
        session: fixture.session,
      ),
    ),
  );
}

class _DetailsHost extends StatelessWidget {
  const _DetailsHost({required this.fixture});
  final ObservationUiFixture fixture;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: FilledButton(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CropObservationDetailsScreen(
            cropCycleId: 12,
            observationId: 41,
            cropLabel: 'Tomato (Crop Cycle #12)',
            observationService: fixture.service,
            session: fixture.session,
          ),
        ),
      ),
      child: const Text('Open'),
    ),
  );
}
```

## 15. Embedded-source comparison

Post-generation verification compared all 12 marked Dart blocks with their working-tree files after CRLF/CR normalization to LF and trailing-newline normalization. Result: 12/12 exact matches.
