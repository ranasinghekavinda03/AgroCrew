import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_cycle_archive_service.dart';
import '../data/crop_observation_correction_service.dart';
import '../data/crop_observation_service.dart';
import '../data/models/crop_observation.dart';
import '../data/models/crop_observation_correction.dart';
import 'crop_observation_correction_history_screen.dart';
import 'crop_observation_labels.dart';

class CropObservationDetailsScreen extends StatefulWidget {
  const CropObservationDetailsScreen({
    super.key,
    required this.cropCycleId,
    required this.observationId,
    required this.cropLabel,
    required this.observationService,
    required this.session,
    this.correctionService,
    this.archiveService,
  });

  final int cropCycleId;
  final int observationId;
  final String cropLabel;
  final CropObservationService observationService;
  final AuthSession session;
  final CropObservationCorrectionService? correctionService;
  final CropCycleArchiveService? archiveService;

  @override
  State<CropObservationDetailsScreen> createState() =>
      _CropObservationDetailsScreenState();
}

class _CropObservationDetailsScreenState
    extends State<CropObservationDetailsScreen> {
  late final int _sessionGeneration;
  int _requestSerial = 0;
  int _historyRequestSerial = 0;
  CropObservation? _observation;
  bool _loading = true;
  bool _refreshing = false;
  bool _routeInvalidating = false;
  bool _unavailable = false;
  String? _error;
  CropObservationCorrectionHistory? _history;
  bool _historyLoading = false;
  String? _historyError;
  CropObservationCorrectionIntent? _pendingUnresolvedIntent;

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
    _historyRequestSerial += 1;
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
    _historyRequestSerial += 1;
    if (mounted) {
      setState(() {
        _observation = null;
        _loading = true;
        _refreshing = false;
        _error = null;
        _history = null;
        _historyLoading = false;
        _historyError = null;
        _pendingUnresolvedIntent = null;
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
      _loadCorrectionHistory();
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

  Future<void> _loadCorrectionHistory() async {
    final service = widget.correctionService;
    if (service == null || _routeInvalidating || !_sessionIsCurrent) return;
    final serial = ++_historyRequestSerial;
    setState(() {
      _historyLoading = true;
      _historyError = null;
    });
    try {
      final history = await service.getCorrectionHistory(
        widget.cropCycleId,
        widget.observationId,
        limit: 20,
        offset: 0,
      );
      if (!mounted ||
          serial != _historyRequestSerial ||
          _routeInvalidating ||
          !_sessionIsCurrent) {
        return;
      }
      setState(() {
        _history = history;
        _historyLoading = false;
      });
    } on CropObservationCorrectionException catch (error) {
      if (!mounted ||
          serial != _historyRequestSerial ||
          _routeInvalidating ||
          !_sessionIsCurrent) {
        return;
      }
      if (error.type == CropObservationCorrectionFailureType.unauthorized ||
          error.type == CropObservationCorrectionFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _historyLoading = false;
        _historyError = error.message;
      });
    } on Object {
      if (!mounted ||
          serial != _historyRequestSerial ||
          _routeInvalidating ||
          !_sessionIsCurrent) {
        return;
      }
      setState(() {
        _historyLoading = false;
        _historyError = 'Unable to load authoritative correction history. The original record remains visible, but is not being claimed as the current latest representation.';
      });
    }
  }

  Future<void> _openCorrectionHistory() async {
    final correctionService = widget.correctionService;
    final archiveService = widget.archiveService;
    if (correctionService == null ||
        archiveService == null ||
        !_sessionIsCurrent ||
        _routeInvalidating) {
      return;
    }
    final result = await Navigator.of(context)
        .push<CropObservationCorrectionHistoryResult>(
          MaterialPageRoute(
            builder: (_) => CropObservationCorrectionHistoryScreen(
              cropCycleId: widget.cropCycleId,
              observationId: widget.observationId,
              cropLabel: widget.cropLabel,
              correctionService: correctionService,
              archiveService: archiveService,
              session: widget.session,
              initialUncertainIntent: _pendingUnresolvedIntent,
            ),
          ),
        );
    if (!mounted || !_sessionIsCurrent) return;
    if (result == null) return;
    setState(() => _pendingUnresolvedIntent = result.unresolvedIntent);
    if (result.requiresInspection) return;
    if (result.changed) {
      await _load();
    } else {
      await _loadCorrectionHistory();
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
            title: 'Original Observation',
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
          if (widget.correctionService != null) ...[
            if (_pendingUnresolvedIntent != null) ...[
              Material(
                key: const Key('observation-details-inspection-required'),
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'A correction may have been saved, but authoritative inspection is still unresolved. Reopen Correction History and complete a fresh inspection before creating another correction.',
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            _correctionAwareSection(),
            const SizedBox(height: 12),
          ],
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
          if (widget.correctionService != null && widget.archiveService != null)
            FilledButton.icon(
              key: const Key('open-correction-history-button'),
              onPressed: _historyLoading ? null : _openCorrectionHistory,
              icon: const Icon(Icons.history_outlined),
              label: const Text('Correction History'),
            ),
          if (widget.correctionService != null && widget.archiveService != null)
            const SizedBox(height: 12),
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

  Widget _correctionAwareSection() {
    if (_historyLoading && _history == null) {
      return const _Section(
        title: 'Latest authoritative representation',
        children: [
          LinearProgressIndicator(),
          SizedBox(height: 12),
          Text('Loading correction history...'),
        ],
      );
    }
    final history = _history;
    if (history == null) {
      return _Section(
        title: 'Latest authoritative representation',
        children: [
          Text(
            _historyError ??
                'The latest authoritative representation is unavailable.',
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('observation-history-retry'),
            onPressed: _loadCorrectionHistory,
            child: const Text('Retry'),
          ),
        ],
      );
    }
    final latest = history.latest;
    return _Section(
      title: 'Latest authoritative representation',
      children: [
        if (_historyLoading) const LinearProgressIndicator(),
        _Detail(
          label: 'Source',
          value: latest.source == CropObservationLatestSource.original
              ? 'Original record'
              : 'Correction #${latest.correctionId}',
        ),
        _Detail(
          label: 'Category',
          value: cropObservationCategoryLabel(latest.category),
        ),
        _Detail(
          label: 'Observation date',
          value: _formatDate(latest.observationDate),
        ),
        _Detail(label: 'Notes', value: latest.notes),
        _Detail(
          label: 'Representation created (UTC)',
          value: _formatTimestamp(latest.createdAt),
        ),
        if (_historyError != null) ...[
          Text(_historyError!),
          TextButton(
            onPressed: _loadCorrectionHistory,
            child: const Text('Retry'),
          ),
        ],
      ],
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
