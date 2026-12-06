import 'package:flutter/material.dart';

import '../../auth/data/auth_session.dart';
import '../data/crop_cycle_archive_service.dart';
import '../data/crop_observation_correction_service.dart';
import '../data/models/crop_observation.dart';
import '../data/models/crop_observation_correction.dart';
import 'crop_observation_labels.dart';

enum AddCropObservationCorrectionOutcome {
  confirmed,
  uncertain,
  conflict,
  cancelled,
}

class AddCropObservationCorrectionResult {
  const AddCropObservationCorrectionResult._(
    this.outcome, {
    this.correction,
    this.intent,
  });

  const AddCropObservationCorrectionResult.confirmed(
    CropObservationCorrection correction,
  ) : this._(
        AddCropObservationCorrectionOutcome.confirmed,
        correction: correction,
      );

  const AddCropObservationCorrectionResult.uncertain(
    CropObservationCorrectionIntent intent,
  ) : this._(AddCropObservationCorrectionOutcome.uncertain, intent: intent);

  const AddCropObservationCorrectionResult.conflict(
    CropObservationCorrectionIntent intent,
  ) : this._(AddCropObservationCorrectionOutcome.conflict, intent: intent);

  const AddCropObservationCorrectionResult.cancelled()
    : this._(AddCropObservationCorrectionOutcome.cancelled);

  final AddCropObservationCorrectionOutcome outcome;
  final CropObservationCorrection? correction;
  final CropObservationCorrectionIntent? intent;
}

class AddCropObservationCorrectionScreen extends StatefulWidget {
  const AddCropObservationCorrectionScreen({
    super.key,
    required this.cropCycleId,
    required this.observationId,
    required this.cropLabel,
    required this.history,
    required this.correctionService,
    required this.archiveService,
    required this.session,
    this.uuidGenerator = generateSecureCorrectionUuid,
  });

  final int cropCycleId;
  final int observationId;
  final String cropLabel;
  final CropObservationCorrectionHistory history;
  final CropObservationCorrectionService correctionService;
  final CropCycleArchiveService archiveService;
  final AuthSession session;
  final CorrectionUuidGenerator uuidGenerator;

  @override
  State<AddCropObservationCorrectionScreen> createState() =>
      _AddCropObservationCorrectionScreenState();
}

class _AddCropObservationCorrectionScreenState
    extends State<AddCropObservationCorrectionScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _date;
  late final TextEditingController _notes;
  final _reason = TextEditingController();
  late CropObservationCategory _category;
  late final int _sessionGeneration;
  int _requestSerial = 0;
  bool _checkingLifecycle = true;
  bool _archived = false;
  bool _submitting = false;
  bool _routeInvalidating = false;
  bool _requiresInspection = false;
  bool _requiresHistoryRefresh = false;
  String? _lifecycleError;
  String? _submitError;
  CropObservationCorrectionIntent? _intent;

  CropObservationLatest get _latest => widget.history.latest;

  @override
  void initState() {
    super.initState();
    _sessionGeneration = widget.session.generation;
    widget.session.addListener(_sessionChanged);
    _date = TextEditingController(text: _formatDate(_latest.observationDate));
    _notes = TextEditingController(text: _latest.notes);
    _category = _latest.category;
    _checkLifecycle();
  }

  @override
  void dispose() {
    _requestSerial += 1;
    widget.session.removeListener(_sessionChanged);
    _date.dispose();
    _notes.dispose();
    _reason.dispose();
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
        _checkingLifecycle = true;
        _submitError = null;
        _intent = null;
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

  Future<void> _checkLifecycle() async {
    if (!_sessionIsCurrent || _routeInvalidating) return;
    final serial = ++_requestSerial;
    setState(() {
      _checkingLifecycle = true;
      _lifecycleError = null;
    });
    try {
      final snapshot = await widget.archiveService.getLifecycleSnapshot(
        widget.cropCycleId,
      );
      if (!_accept(serial)) return;
      setState(() {
        _checkingLifecycle = false;
        _archived = snapshot.isArchived;
      });
    } on CropCycleArchiveException catch (error) {
      if (!_accept(serial)) return;
      if (error.type == CropCycleArchiveFailureType.unauthorized ||
          error.type == CropCycleArchiveFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _checkingLifecycle = false;
        _lifecycleError = error.message;
      });
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _checkingLifecycle = false;
        _lifecycleError =
            'Unable to verify whether this Crop Cycle is editable.';
      });
    }
  }

  Future<void> _pickDate() async {
    if (!_canEdit) return;
    final initial = _parseDate(_date.text) ?? _latest.observationDate;
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      helpText: 'Choose corrected observation date',
    );
    if (selected != null && mounted && _canEdit) {
      setState(() => _date.text = _formatDate(selected));
    }
  }

  bool get _canEdit =>
      !_checkingLifecycle &&
      !_archived &&
      _lifecycleError == null &&
      !_submitting &&
      !_requiresInspection &&
      !_requiresHistoryRefresh &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  bool get _canExitWithoutSubmitting =>
      !_submitting &&
      !_requiresInspection &&
      !_requiresHistoryRefresh &&
      !_routeInvalidating &&
      _sessionIsCurrent;

  Future<void> _submit() async {
    if (!_canEdit || !_formKey.currentState!.validate()) return;
    late final CropObservationCorrectionIntent intent;
    try {
      intent = CropObservationCorrectionIntent.create(
        cropCycleId: widget.cropCycleId,
        observationId: widget.observationId,
        request: CropObservationCorrectionCreate(
          supersedesCorrectionId: _latest.correctionId,
          observationDate: _parseDate(_date.text)!,
          category: _category,
          notes: _notes.text,
          reason: _reason.text,
        ),
        uuidGenerator: widget.uuidGenerator,
      );
    } on FormatException {
      setState(() => _submitError = 'Review the correction information.');
      return;
    }
    _intent = intent;
    final serial = ++_requestSerial;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final correction = await widget.correctionService.createCorrection(
        intent,
      );
      if (!_accept(serial)) return;
      if (!mounted) return;
      Navigator.of(context)
          .pop(AddCropObservationCorrectionResult.confirmed(correction));
    } on CropObservationCorrectionException catch (error) {
      if (!_accept(serial)) return;
      if (error.type == CropObservationCorrectionFailureType.unauthorized ||
          error.type == CropObservationCorrectionFailureType.staleSession) {
        _invalidateProtectedRoute();
        return;
      }
      setState(() {
        _submitting = false;
        _requiresInspection =
            error.type ==
            CropObservationCorrectionFailureType.ambiguousCreation;
        _requiresHistoryRefresh =
            error.type == CropObservationCorrectionFailureType.conflict;
        _submitError =
            error.type == CropObservationCorrectionFailureType.conflict
            ? 'The Observation history changed or the Crop Cycle became read-only. Return to refresh authoritative history before creating another correction.'
            : error.message;
      });
    } on Object {
      if (!_accept(serial)) return;
      setState(() {
        _submitting = false;
        _requiresInspection = true;
        _submitError = 'The correction may have been saved. Review the correction history before trying again.';
      });
    }
  }

  void _cancel() {
    if (_canExitWithoutSubmitting) {
      Navigator.of(context)
          .pop(const AddCropObservationCorrectionResult.cancelled());
    }
  }

  void _returnForConflictRefresh() {
    final intent = _intent;
    if (!_submitting && _requiresHistoryRefresh && intent != null) {
      Navigator.of(context)
          .pop(AddCropObservationCorrectionResult.conflict(intent));
    }
  }

  void _inspectHistory() {
    final intent = _intent;
    if (!_submitting && _requiresInspection && intent != null) {
      Navigator.of(context)
          .pop(AddCropObservationCorrectionResult.uncertain(intent));
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => PopScope<AddCropObservationCorrectionResult>(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && _canExitWithoutSubmitting) _cancel();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Correct Observation'),
        actions: [
          TextButton(
            key: const Key('cancel-correction-button'),
            onPressed: _canExitWithoutSubmitting ? _cancel : null,
            child: const Text('Cancel'),
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            key: const Key('correction-form'),
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Notice(
                        icon: Icons.history_outlined,
                        text: 'This creates a new immutable correction. The original Observation and all earlier corrections will be preserved.',
                      ),
                      const SizedBox(height: 16),
                      _ReadOnlyValue(
                        label: 'Crop Cycle',
                        value: widget.cropLabel,
                        key: const Key('correction-crop-cycle'),
                      ),
                      const SizedBox(height: 12),
                      _ReadOnlyValue(
                        label: 'Original Observation',
                        value: 'Observation #${widget.observationId}',
                        key: const Key('correction-observation-id'),
                      ),
                      const SizedBox(height: 12),
                      _ReadOnlyValue(
                        label: 'Current authoritative version',
                        value:
                            _latest.source ==
                                CropObservationLatestSource.original
                            ? 'Original record'
                            : 'Correction #${_latest.correctionId}',
                      ),
                      const SizedBox(height: 16),
                      if (_checkingLifecycle) ...[
                        const LinearProgressIndicator(
                          key: Key('correction-lifecycle-loading'),
                        ),
                        const SizedBox(height: 12),
                        const Text('Checking Crop Cycle status...'),
                        const SizedBox(height: 16),
                      ],
                      if (_archived)
                        const _Notice(
                          key: Key('correction-archived-banner'),
                          icon: Icons.archive_outlined,
                          text: 'This Crop Cycle is archived. Its history is readable, but new corrections are not allowed.',
                        ),
                      if (_lifecycleError != null)
                        _ActionNotice(
                          key: const Key('correction-lifecycle-error'),
                          text: _lifecycleError!,
                          actionLabel: 'Retry',
                          onPressed: _checkLifecycle,
                        ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('correction-date-field'),
                        controller: _date,
                        enabled: _canEdit,
                        validator: _dateValidator,
                        keyboardType: TextInputType.datetime,
                        decoration: InputDecoration(
                          labelText: 'Corrected observation date *',
                          hintText: 'YYYY-MM-DD',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: 'Choose corrected observation date',
                            onPressed: _canEdit ? _pickDate : null,
                            icon: const Icon(Icons.calendar_month_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<CropObservationCategory>(
                        key: const Key('correction-category-field'),
                        initialValue: _category,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Corrected category *',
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
                        onChanged: _canEdit
                            ? (value) {
                                if (value != null) {
                                  setState(() => _category = value);
                                }
                              }
                            : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('correction-notes-field'),
                        controller: _notes,
                        enabled: _canEdit,
                        minLines: 5,
                        maxLines: 12,
                        validator: _notesValidator,
                        decoration: const InputDecoration(
                          labelText: 'Corrected notes *',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                          helperText: 'Up to 10,000 Unicode characters',
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: const Key('correction-reason-field'),
                        controller: _reason,
                        enabled: _canEdit,
                        minLines: 3,
                        maxLines: 8,
                        validator: _reasonValidator,
                        decoration: const InputDecoration(
                          labelText: 'Reason for correction *',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                          helperText: 'Up to 2,000 Unicode characters',
                        ),
                      ),
                      if (_submitError != null) ...[
                        const SizedBox(height: 16),
                        _Notice(
                          key: const Key('correction-submit-error'),
                          icon: _requiresInspection
                              ? Icons.warning_amber_rounded
                              : Icons.error_outline,
                          text: _submitError!,
                          error: true,
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (_requiresInspection)
                        FilledButton.icon(
                          key: const Key('inspect-correction-history-button'),
                          onPressed: _inspectHistory,
                          icon: const Icon(Icons.manage_search_outlined),
                          label: const Text('Inspect Correction History'),
                        )
                      else if (_requiresHistoryRefresh)
                        FilledButton.icon(
                          key: const Key('refresh-conflicted-history-button'),
                          onPressed: _returnForConflictRefresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh Correction History'),
                        )
                      else
                        FilledButton.icon(
                          key: const Key('save-correction-button'),
                          onPressed: _canEdit ? _submit : null,
                          icon: _submitting
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                          label: Text(
                            _submitting
                                ? 'Saving correction...'
                                : 'Create Correction',
                          ),
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        key: const Key('cancel-correction-bottom-button'),
                        onPressed: _canExitWithoutSubmitting ? _cancel : null,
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

class _ReadOnlyValue extends StatelessWidget {
  const _ReadOnlyValue({super.key, required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      prefixIcon: const Icon(Icons.lock_outline),
    ),
    child: Text(value),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({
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

class _ActionNotice extends StatelessWidget {
  const _ActionNotice({
    super.key,
    required this.text,
    required this.actionLabel,
    required this.onPressed,
  });
  final String text;
  final String actionLabel;
  final VoidCallback onPressed;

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
            child: TextButton(onPressed: onPressed, child: Text(actionLabel)),
          ),
        ],
      ),
    ),
  );
}

String? _dateValidator(String? value) {
  if (value == null || value.trim().isEmpty) {
    return 'Enter an observation date.';
  }
  if (_parseDate(value) == null) {
    return 'Use a valid calendar date in YYYY-MM-DD format.';
  }
  return null;
}

String? _notesValidator(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Enter corrected observation notes.';
  if (text.runes.length > 10000) {
    return 'Notes must be 10,000 Unicode characters or fewer.';
  }
  return null;
}

String? _reasonValidator(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Explain why this correction is needed.';
  if (text.runes.length > 2000) {
    return 'Reason must be 2,000 Unicode characters or fewer.';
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
