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
