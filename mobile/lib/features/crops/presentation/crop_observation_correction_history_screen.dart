import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_cycle_archive_service.dart';
import '../data/crop_observation_correction_service.dart';
import '../data/models/crop_observation.dart';
import '../data/models/crop_observation_correction.dart';
import '../data/models/crop_cycle_archive.dart';
import 'add_crop_observation_correction_screen.dart';
import 'crop_observation_labels.dart';

class CropObservationCorrectionHistoryResult {
  const CropObservationCorrectionHistoryResult({
    required this.changed,
    this.unresolvedIntent,
  });

  final bool changed;
  final CropObservationCorrectionIntent? unresolvedIntent;

  bool get requiresInspection => unresolvedIntent != null;
}

class CropObservationCorrectionHistoryScreen extends StatefulWidget {
  const CropObservationCorrectionHistoryScreen({
    super.key,
    required this.cropCycleId,
    required this.observationId,
    required this.cropLabel,
    required this.correctionService,
    required this.archiveService,
    required this.session,
    this.initialUncertainIntent,
  });

  final int cropCycleId;
  final int observationId;
  final String cropLabel;
  final CropObservationCorrectionService correctionService;
  final CropCycleArchiveService archiveService;
  final AuthSession session;
  final CropObservationCorrectionIntent? initialUncertainIntent;

  @override
  State<CropObservationCorrectionHistoryScreen> createState() =>
      _CropObservationCorrectionHistoryScreenState();
}

class _CropObservationCorrectionHistoryScreenState
    extends State<CropObservationCorrectionHistoryScreen> {
  static const _pageSize = 20;
  final List<CropObservationCorrection> _corrections = [];
  late final int _sessionGeneration;
  int _requestSerial = 0;
  int _nextOffset = 0;
  bool _loading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _routeInvalidating = false;
  bool _parentUnavailable = false;
  bool _archiveKnown = false;
  bool _archived = false;
  bool _chainChanged = false;
  bool _changed = false;
  bool _historyAuthoritativeForMutation = false;
  bool _correctionRouteActive = false;
  String? _initialError;
  String? _refreshError;
  String? _loadMoreError;
  String? _archiveError;
  String? _notice;
  CropObservation? _original;
  CropObservationLatest? _latest;
  CropObservationCorrectionIntent? _unresolvedIntent;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    _unresolvedIntent = widget.initialUncertainIntent;
    widget.session.addListener(_sessionChanged);
    if (widget.cropCycleId <= 0 || widget.observationId <= 0) {
      _loading = false;
      _parentUnavailable = true;
      _initialError = 'This Observation is unavailable.';
    } else if (!_sessionIsCurrent) {
      _invalidateProtectedRoute();
    } else {
      _refresh();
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
        _corrections.clear();
        _original = null;
        _latest = null;
        _loading = true;
        _unresolvedIntent = null;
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

  Future<void> _refresh() async {
    if (_routeInvalidating || !_sessionIsCurrent) return;
    final serial = ++_requestSerial;
    setState(() {
      _initialError = null;
      _refreshError = null;
      _loadMoreError = null;
      _archiveError = null;
      _historyAuthoritativeForMutation = false;
      _loadingMore = false;
      if (_original == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
    });
    try {
      final results = await Future.wait<Object>([
        widget.correctionService.getCorrectionHistory(
          widget.cropCycleId,
          widget.observationId,
          limit: _pageSize,
          offset: 0,
        ),
        widget.archiveService.getLifecycleSnapshot(widget.cropCycleId),
      ]);
      if (!_accept(serial)) return;
      final history = results[0] as CropObservationCorrectionHistory;
      final lifecycle = results[1] as CropCycleArchiveSnapshot;
      final ids = <int>{};
      setState(() {
        _original = history.original;
        _latest = history.latest;
        _corrections
          ..clear()
          ..addAll(history.corrections.where((item) => ids.add(item.id)));
        _nextOffset = history.corrections.length;
        _hasMore = history.corrections.length == _pageSize;
        _loading = false;
        _refreshing = false;
        _archiveKnown = true;
        _archived = lifecycle.isArchived;
        _parentUnavailable = false;
        _chainChanged = false;
        _historyAuthoritativeForMutation = true;
        if (_unresolvedIntent != null) {
          _notice = 'Authoritative history inspection completed. It shows the current server history, but cannot prove whether the earlier idempotency key committed. Review it carefully before creating a genuinely new correction.';
          _unresolvedIntent = null;
        }
      });
    } on CropObservationCorrectionException catch (error) {
      if (!_accept(serial)) return;
      if (_terminalCorrection(error.type)) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _loading = false;
        _refreshing = false;
        _historyAuthoritativeForMutation = false;
        if (error.type == CropObservationCorrectionFailureType.notFound) {
          _parentUnavailable = true;
          _initialError = 'This Crop Cycle or Observation is unavailable.';
        } else if (_original == null) {
          _initialError = error.message;
        } else {
          _refreshError = error.message;
        }
      });
    } on CropCycleArchiveException catch (error) {
      if (!_accept(serial)) return;
      if (_terminalArchive(error.type)) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _loading = false;
        _refreshing = false;
        _historyAuthoritativeForMutation = false;
        _archiveKnown = false;
        _archiveError = error.message;
        if (_original == null) {
          _initialError = 'Unable to verify the Crop Cycle and correction history. Please try again.';
        } else {
          _refreshError = 'Unable to verify the Crop Cycle status. Correction actions remain disabled.';
        }
      });
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _historyAuthoritativeForMutation = false;
        if (_original == null) {
          _initialError =
              'Unable to load correction history. Please try again.';
        } else {
          _refreshError = 'Unable to refresh correction history. Verified records remain visible.';
        }
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore ||
        !_hasMore ||
        _refreshing ||
        _chainChanged ||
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
      final page = await widget.correctionService.getCorrectionHistory(
        widget.cropCycleId,
        widget.observationId,
        limit: _pageSize,
        offset: offset,
      );
      if (!_accept(serial)) return;
      if (!_sameSnapshot(page)) {
        setState(() {
          _loadingMore = false;
          _chainChanged = true;
          _hasMore = false;
          _loadMoreError = 'The correction chain changed while pages were loading. Refresh to view one consistent authoritative snapshot.';
        });
        return;
      }
      final ids = _corrections.map((item) => item.id).toSet();
      setState(() {
        for (final correction in page.corrections) {
          if (ids.add(correction.id)) _corrections.add(correction);
        }
        _nextOffset = offset + page.corrections.length;
        _hasMore = page.corrections.length == _pageSize;
        _loadingMore = false;
      });
    } on CropObservationCorrectionException catch (error) {
      if (!_accept(serial)) return;
      if (_terminalCorrection(error.type)) {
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
        _loadMoreError =
            'Unable to load more corrections. Verified records remain visible.';
      });
    }
  }

  bool _sameSnapshot(CropObservationCorrectionHistory page) {
    final original = _original;
    final latest = _latest;
    if (original == null || latest == null) return false;
    return page.original.id == original.id &&
        page.original.cropCycleId == original.cropCycleId &&
        page.original.observationDate == original.observationDate &&
        page.original.category == original.category &&
        page.original.notes == original.notes &&
        page.original.createdAt == original.createdAt &&
        page.original.updatedAt == original.updatedAt &&
        page.latest.source == latest.source &&
        page.latest.correctionId == latest.correctionId &&
        page.latest.observationDate == latest.observationDate &&
        page.latest.category == latest.category &&
        page.latest.notes == latest.notes &&
        page.latest.createdAt == latest.createdAt;
  }

  Future<void> _createCorrection() async {
    final original = _original;
    final latest = _latest;
    if (original == null ||
        latest == null ||
        !_archiveKnown ||
        _archived ||
        _chainChanged ||
        _unresolvedIntent != null ||
        _correctionRouteActive ||
        !_historyAuthoritativeForMutation ||
        !_sessionIsCurrent ||
        _routeInvalidating) {
      return;
    }
    final history = CropObservationCorrectionHistory(
      original: original,
      corrections: List.unmodifiable(_corrections),
      latest: latest,
      limit: _pageSize,
      offset: 0,
    );
    setState(() => _correctionRouteActive = true);
    try {
      final result = await Navigator.of(context)
          .push<AddCropObservationCorrectionResult>(
            MaterialPageRoute(
              builder: (_) => AddCropObservationCorrectionScreen(
                cropCycleId: widget.cropCycleId,
                observationId: widget.observationId,
                cropLabel: widget.cropLabel,
                history: history,
                correctionService: widget.correctionService,
                archiveService: widget.archiveService,
                session: widget.session,
              ),
            ),
          );
      if (!mounted || !_sessionIsCurrent || result == null) return;
      switch (result.outcome) {
        case AddCropObservationCorrectionOutcome.cancelled:
          return;
        case AddCropObservationCorrectionOutcome.confirmed:
          setState(() {
            _changed = true;
            _historyAuthoritativeForMutation = false;
            _notice = 'Correction saved. Refreshing authoritative history; the original record remains preserved.';
          });
          await _refresh();
          return;
        case AddCropObservationCorrectionOutcome.uncertain:
          setState(() {
            _unresolvedIntent = result.intent;
            _historyAuthoritativeForMutation = false;
            _notice = 'The correction may have been saved. An authoritative post-mutation inspection is required before another correction can be created.';
          });
          await _refresh();
          return;
        case AddCropObservationCorrectionOutcome.conflict:
          setState(() {
            _historyAuthoritativeForMutation = false;
            _notice = 'The correction was not created because authoritative state changed. Refreshing history before another correction is allowed.';
          });
          await _refresh();
          return;
      }
    } finally {
      if (mounted && _sessionIsCurrent && !_routeInvalidating) {
        setState(() => _correctionRouteActive = false);
      }
    }
  }

  bool _terminalCorrection(CropObservationCorrectionFailureType type) =>
      type == CropObservationCorrectionFailureType.unauthorized ||
      type == CropObservationCorrectionFailureType.staleSession;

  bool _terminalArchive(CropCycleArchiveFailureType type) =>
      type == CropCycleArchiveFailureType.unauthorized ||
      type == CropCycleArchiveFailureType.staleSession;

  void _close() => Navigator.of(context).pop(
    CropObservationCorrectionHistoryResult(
      changed: _changed,
      unresolvedIntent: _unresolvedIntent,
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && !_loadingMore && !_refreshing) _close();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Correction History'),
        leading: IconButton(
          key: const Key('correction-history-back'),
          tooltip: 'Return to Observation Details',
          onPressed: _loadingMore || _refreshing ? null : _close,
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            key: const Key('correction-history-refresh'),
            tooltip: 'Refresh authoritative correction history',
            onPressed: _refreshing ? null : _refresh,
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
            constraints: const BoxConstraints(maxWidth: 820),
            child: _body(),
          ),
        ),
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              key: const Key('create-correction-button'),
              onPressed: _createCorrection,
              icon: const Icon(Icons.add),
              label: const Text('Create Correction'),
            )
          : null,
    ),
  );

  bool get _canCreate =>
      _original != null &&
      _latest != null &&
      _archiveKnown &&
      !_archived &&
      !_chainChanged &&
      _unresolvedIntent == null &&
      _historyAuthoritativeForMutation &&
      !_correctionRouteActive &&
      !_refreshing &&
      !_routeInvalidating;

  Widget _body() {
    if (_loading && _original == null) {
      return const Center(
        child: Column(
          key: Key('correction-history-loading'),
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Loading authoritative correction history...'),
          ],
        ),
      );
    }
    if (_original == null) {
      return ListView(
        key: Key(
          _parentUnavailable
              ? 'correction-history-unavailable'
              : 'correction-history-error',
        ),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 100),
          Icon(
            _parentUnavailable
                ? Icons.hide_source_outlined
                : Icons.cloud_off_outlined,
            size: 52,
          ),
          const SizedBox(height: 16),
          Text(
            _initialError ?? 'Unable to load correction history.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const Key('correction-history-retry'),
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      );
    }
    final original = _original!;
    final latest = _latest!;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        key: const Key('correction-history-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        children: [
          if (_refreshing) const LinearProgressIndicator(),
          if (_notice != null) ...[
            _Banner(
              key: const Key('correction-history-notice'),
              icon: Icons.info_outline,
              text: _notice!,
            ),
            const SizedBox(height: 12),
          ],
          if (_unresolvedIntent != null) ...[
            const _Banner(
              key: Key('correction-history-inspection-required'),
              icon: Icons.warning_amber_rounded,
              text: 'The correction may have been saved. Inspection is unresolved until a fresh authoritative history request succeeds.',
              error: true,
            ),
            const SizedBox(height: 12),
          ],
          if (_archived) ...[
            const _Banner(
              key: Key('correction-history-archived'),
              icon: Icons.archive_outlined,
              text: 'This Crop Cycle is archived. Observation history remains readable, but corrections are read-only.',
            ),
            const SizedBox(height: 12),
          ],
          if (_archiveError != null) ...[
            _ErrorBanner(text: _archiveError!, onRetry: _refresh),
            const SizedBox(height: 12),
          ],
          if (_refreshError != null) ...[
            _ErrorBanner(
              key: const Key('correction-history-refresh-error'),
              text: _refreshError!,
              onRetry: _refresh,
            ),
            const SizedBox(height: 12),
          ],
          _SnapshotCard(
            key: const Key('correction-latest-card'),
            title: 'Latest authoritative representation',
            badge: latest.source == CropObservationLatestSource.original
                ? 'Original'
                : 'Current correction #${latest.correctionId}',
            date: latest.observationDate,
            category: latest.category,
            notes: latest.notes,
            timestampLabel: 'Created (UTC)',
            timestamp: latest.createdAt,
          ),
          const SizedBox(height: 12),
          _SnapshotCard(
            key: const Key('correction-original-card'),
            title: 'Original Observation',
            badge: latest.source == CropObservationLatestSource.original
                ? 'Current latest'
                : 'Preserved original',
            date: original.observationDate,
            category: original.category,
            notes: original.notes,
            timestampLabel: 'Created (UTC)',
            timestamp: original.createdAt,
            extraTimestampLabel: 'Last updated (UTC)',
            extraTimestamp: original.updatedAt,
          ),
          const SizedBox(height: 20),
          Text(
            'Farmer-authored corrections',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (_corrections.isEmpty)
            const Card(
              key: Key('correction-history-empty'),
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'No corrections have been recorded. The original Observation is the latest authoritative representation.',
                ),
              ),
            )
          else
            for (var index = 0; index < _corrections.length; index++) ...[
              _CorrectionCard(
                correction: _corrections[index],
                version: index + 1,
                isLatest: _corrections[index].id == latest.correctionId,
              ),
              const SizedBox(height: 10),
            ],
          if (_loadMoreError != null) ...[
            _ErrorBanner(
              key: const Key('correction-load-more-error'),
              text: _loadMoreError!,
              onRetry: _chainChanged ? _refresh : _loadMore,
              actionLabel: _chainChanged ? 'Refresh' : 'Retry',
            ),
            const SizedBox(height: 12),
          ],
          if (_hasMore)
            OutlinedButton.icon(
              key: const Key('correction-load-more'),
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

class _SnapshotCard extends StatelessWidget {
  const _SnapshotCard({
    super.key,
    required this.title,
    required this.badge,
    required this.date,
    required this.category,
    required this.notes,
    required this.timestampLabel,
    required this.timestamp,
    this.extraTimestampLabel,
    this.extraTimestamp,
  });
  final String title;
  final String badge;
  final DateTime date;
  final CropObservationCategory category;
  final String notes;
  final String timestampLabel;
  final DateTime timestamp;
  final String? extraTimestampLabel;
  final DateTime? extraTimestamp;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              Chip(label: Text(badge)),
            ],
          ),
          _Value(label: 'Observation date', value: _formatDate(date)),
          _Value(
            label: 'Category',
            value: cropObservationCategoryLabel(category),
          ),
          _Value(label: 'Notes', value: notes),
          _Value(label: timestampLabel, value: _formatTimestamp(timestamp)),
          if (extraTimestampLabel != null && extraTimestamp != null)
            _Value(
              label: extraTimestampLabel!,
              value: _formatTimestamp(extraTimestamp!),
            ),
        ],
      ),
    ),
  );
}

class _CorrectionCard extends StatelessWidget {
  const _CorrectionCard({
    required this.correction,
    required this.version,
    required this.isLatest,
  });
  final CropObservationCorrection correction;
  final int version;
  final bool isLatest;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('correction-card-${correction.id}'),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Correction $version',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Chip(label: Text(isLatest ? 'Current latest' : 'Historical')),
            ],
          ),
          _Value(label: 'Correction ID', value: '${correction.id}'),
          _Value(
            label: 'Supersedes correction',
            value:
                correction.supersedesCorrectionId?.toString() ??
                'Original Observation',
          ),
          _Value(
            label: 'Observation date',
            value: _formatDate(correction.observationDate),
          ),
          _Value(
            label: 'Category',
            value: cropObservationCategoryLabel(correction.category),
          ),
          _Value(label: 'Corrected notes', value: correction.notes),
          _Value(label: 'Reason', value: correction.reason),
          _Value(
            label: 'Created (UTC)',
            value: _formatTimestamp(correction.createdAt),
          ),
        ],
      ),
    ),
  );
}

class _Value extends StatelessWidget {
  const _Value({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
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

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.text,
    this.error = false,
  });
  final IconData icon;
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: error ? colors.errorContainer : colors.secondaryContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    super.key,
    required this.text,
    required this.onRetry,
    this.actionLabel = 'Retry',
  });
  final String text;
  final VoidCallback onRetry;
  final String actionLabel;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.errorContainer,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onRetry, child: Text(actionLabel)),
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
      '${utc.second.toString().padLeft(2, '0')} UTC';
}
