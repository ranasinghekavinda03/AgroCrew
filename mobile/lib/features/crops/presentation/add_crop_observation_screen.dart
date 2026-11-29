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
