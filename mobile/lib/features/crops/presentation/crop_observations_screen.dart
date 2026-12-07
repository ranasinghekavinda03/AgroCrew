import 'dart:async';

import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_observation_service.dart';
import '../data/crop_cycle_archive_service.dart';
import '../data/crop_observation_correction_service.dart';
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
    this.correctionService,
    this.archiveService,
  });

  final int cropCycleId;
  final String? cropLabel;
  final CropObservationService observationService;
  final AuthSession session;
  final CropObservationCorrectionService? correctionService;
  final CropCycleArchiveService? archiveService;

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
  bool _archiveStateVerified = false;
  bool _parentArchived = false;
  bool _archiveStateLoading = false;
  String? _archiveStateError;
  String? _initialError;
  String? _refreshError;
  String? _loadMoreError;
  String? _inspectionMessage;
  AddCropObservationOutcome? _pendingCreationOutcome;
  int? _postCreationRequestBoundary;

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
      _loadArchiveState();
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
        _pendingCreationOutcome = null;
        _postCreationRequestBoundary = null;
        _inspectionMessage = null;
        _archiveStateVerified = false;
        _parentArchived = false;
        _archiveStateLoading = false;
        _archiveStateError = null;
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
      final qualifiesForPostCreationInspection =
          _qualifiesForPostCreationInspection(serial);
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
        if (qualifiesForPostCreationInspection) {
          if (_pendingCreationOutcome == AddCropObservationOutcome.uncertain) {
            _inspectionMessage = 'The observation may have been saved. The authoritative timeline was refreshed; review existing entries before repeating the uncertain submission.';
          } else {
            _inspectionMessage =
                'Observation saved. The authoritative timeline was refreshed.';
          }
          _pendingCreationOutcome = null;
          _postCreationRequestBoundary = null;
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
        _recordPostCreationRefreshFailure(serial);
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
        _recordPostCreationRefreshFailure(serial);
      });
      await _runDeferredRefresh();
    }
  }

  Future<void> _loadArchiveState() async {
    final service = widget.archiveService;
    if (service == null) {
      if (mounted) setState(() => _archiveStateVerified = true);
      return;
    }
    if (_routeInvalidating || !_sessionIsCurrent || _archiveStateLoading) {
      return;
    }
    final generation = _sessionGeneration;
    setState(() {
      _archiveStateLoading = true;
      _archiveStateError = null;
    });
    try {
      final snapshot = await service.getLifecycleSnapshot(widget.cropCycleId);
      if (!mounted ||
          _routeInvalidating ||
          !widget.session.isCurrentGeneration(generation)) {
        return;
      }
      setState(() {
        _archiveStateLoading = false;
        _archiveStateVerified = true;
        _parentArchived = snapshot.isArchived;
      });
    } on CropCycleArchiveException catch (error) {
      if (!mounted ||
          _routeInvalidating ||
          !widget.session.isCurrentGeneration(generation)) {
        return;
      }
      if (error.type == CropCycleArchiveFailureType.unauthorized ||
          error.type == CropCycleArchiveFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _archiveStateLoading = false;
        _archiveStateVerified = false;
        _archiveStateError = error.message;
      });
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait<void>([
      _loadFirstPage(refresh: true),
      _loadArchiveState(),
    ]);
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
    if (!_sessionIsCurrent ||
        _routeInvalidating ||
        _parentUnavailable ||
        !_archiveStateVerified ||
        _parentArchived ||
        _uncertainInspectionRequired) {
      return;
    }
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
      _pendingCreationOutcome = result.outcome;
      _postCreationRequestBoundary = _requestSerial;
      _inspectionMessage = result.outcome == AddCropObservationOutcome.uncertain
          ? 'The observation may have been saved. An authoritative refresh is required before adding another observation.'
          : 'Observation saved. Refreshing the authoritative timeline.';
    });
    await _loadFirstPage(refresh: true);
  }

  bool get _uncertainInspectionRequired =>
      _pendingCreationOutcome == AddCropObservationOutcome.uncertain &&
      _postCreationRequestBoundary != null;

  bool _qualifiesForPostCreationInspection(int serial) {
    final boundary = _postCreationRequestBoundary;
    return boundary != null && serial > boundary;
  }

  void _recordPostCreationRefreshFailure(int serial) {
    if (!_qualifiesForPostCreationInspection(serial)) return;
    if (_pendingCreationOutcome == AddCropObservationOutcome.uncertain) {
      _inspectionMessage = 'The observation may have been saved. An authoritative refresh is required before adding another observation.';
    } else if (_pendingCreationOutcome == AddCropObservationOutcome.confirmed) {
      _inspectionMessage = 'Observation saved, but the timeline could not be refreshed. Retry the authoritative refresh.';
    }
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
          correctionService: widget.correctionService,
          archiveService: widget.archiveService,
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
              : _refreshAll,
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
        ),
      ],
    ),
    floatingActionButton: _parentUnavailable ||
            !_archiveStateVerified ||
            _parentArchived
        ? null
        : FloatingActionButton.extended(
            key: const Key('add-observation-button'),
            onPressed: _uncertainInspectionRequired ? null : _addObservation,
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
      if (_uncertainInspectionRequired) {
        return _InspectionLoading(message: _inspectionMessage!);
      }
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
        message: _uncertainInspectionRequired
            ? '${_inspectionMessage!}\n\n${_initialError ?? 'This crop cycle is unavailable.'}'
            : _initialError ?? 'This crop cycle is unavailable.',
        actionLabel: 'Return to Crop Cycle',
        onAction: () => Navigator.of(context).pop(),
      );
    }
    if (_initialError != null && _observations.isEmpty) {
      if (_uncertainInspectionRequired) {
        return _InspectionError(
          error: _initialError!,
          warning: _inspectionMessage!,
          onRetry: () => _loadFirstPage(refresh: true),
        );
      }
      return _StateMessage(
        key: const Key('observations-error'),
        message: _initialError!,
        actionLabel: 'Retry',
        onAction: _loadFirstPage,
      );
    }
    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        key: const Key('observations-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 104),
        children: [
          Text(_parentLabel, style: Theme.of(context).textTheme.titleMedium),
          if (_parentArchived) ...[
            const SizedBox(height: 12),
            Material(
              key: const Key('archived-observations-read-only'),
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'This CropCycle is archived. Its observation timeline is readable, but new observations are disabled until restoration.',
                ),
              ),
            ),
          ],
          if (_archiveStateLoading) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(
              key: Key('observation-archive-state-loading'),
            ),
          ],
          if (_archiveStateError != null) ...[
            const SizedBox(height: 12),
            _InlineError(
              message: 'Archive state could not be verified. New observations remain disabled. ${_archiveStateError!}',
              onRetry: _loadArchiveState,
            ),
          ],
          if (_refreshing) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(key: Key('observations-refreshing')),
          ],
          if (_inspectionMessage != null) ...[
            const SizedBox(height: 12),
            _Notice(
              message: _inspectionMessage!,
              onRetry: _uncertainInspectionRequired && !_firstPageActive
                  ? () => _loadFirstPage(refresh: true)
                  : null,
            ),
          ],
          if (_refreshError != null) ...[
            const SizedBox(height: 12),
            _InlineError(
              message: _refreshError!,
              onRetry: () => _loadFirstPage(refresh: true),
            ),
          ],
          if (widget.correctionService != null) ...[
            const SizedBox(height: 12),
            const _TimelineContractNotice(),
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
                      onPressed: _uncertainInspectionRequired ||
                              !_archiveStateVerified ||
                              _parentArchived
                          ? null
                          : _addObservation,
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
            Text(
              'Original record preview',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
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

class _TimelineContractNotice extends StatelessWidget {
  const _TimelineContractNotice();

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('observation-timeline-original-preview-notice'),
    color: Theme.of(context).colorScheme.secondaryContainer,
    borderRadius: BorderRadius.circular(12),
    child: const Padding(
      padding: EdgeInsets.all(16),
      child: Text(
        'Timeline cards preview the original recorded values and keep the backend\'s original ordering. Open Observation Details for the latest authoritative corrected representation.',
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
  const _Notice({required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Material(
    key: const Key('observations-inspection-message'),
    color: Theme.of(context).colorScheme.secondaryContainer,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message),
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const Key('retry-observation-inspection'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry Inspection'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _InspectionLoading extends StatelessWidget {
  const _InspectionLoading({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => ListView(
    key: const Key('observation-inspection-loading'),
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.all(24),
    children: [
      _Notice(message: message),
      const SizedBox(height: 32),
      const Center(child: CircularProgressIndicator()),
      const SizedBox(height: 16),
      const Text(
        'Refreshing the authoritative observation timeline...',
        textAlign: TextAlign.center,
      ),
    ],
  );
}

class _InspectionError extends StatelessWidget {
  const _InspectionError({
    required this.error,
    required this.warning,
    required this.onRetry,
  });

  final String error;
  final String warning;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    key: const Key('observation-inspection-error'),
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.all(24),
    children: [
      _Notice(message: warning),
      const SizedBox(height: 12),
      Material(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
        child: Padding(padding: const EdgeInsets.all(16), child: Text(error)),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        key: const Key('retry-observation-inspection'),
        onPressed: onRetry,
        icon: const Icon(Icons.refresh),
        label: const Text('Retry Inspection'),
      ),
    ],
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
