import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../model/authorization/account.dart';
import '../../../repo/authorization/client_profile_repository.dart';
import '../../../model/authorization/profile_age.dart';
import '../../authorization/widgets/profile_guardian_consent.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../viewmodel/health_assessment/client_details_controller.dart';
import '../../authorization/widgets/client_profile_form_fields.dart';
import 'client_journey_overview.dart';
import 'intake_form_fields.dart';

class ClientDetailsForm extends ConsumerStatefulWidget {
  const ClientDetailsForm({
    super.key,
    required this.clientId,
    this.onFinishJourney,
    this.onBackToOverview,
    this.finishingJourney = false,
    this.journeyError,
  });

  final String clientId;
  final Future<void> Function({
    required bool skipped,
    double? heightCm,
    double? weightKg,
  })?
  onFinishJourney;
  final VoidCallback? onBackToOverview;
  final bool finishingJourney;
  final String? journeyError;

  @override
  ConsumerState<ClientDetailsForm> createState() => _ClientDetailsFormState();
}

class _ClientDetailsFormState extends ConsumerState<ClientDetailsForm> {
  static const _draftSaveDelay = Duration(milliseconds: 650);

  final _controllers = {
    for (final field in IntakeField.values) field: TextEditingController(),
  };
  final _name = TextEditingController();
  final _birthDate = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _profileFieldKeys = {
    for (final field in ClientProfileField.values) field: GlobalKey(),
  };
  ClientProfile? _profile;
  String _gender = '';
  String? _guardianPromptedFor;
  bool _guardianConfirmed = false;
  bool _guardianDialogOpen = false;
  final _heightFeet = TextEditingController();
  final _heightInches = TextEditingController();
  final _healthFieldKeys = {
    for (final field in IntakeField.values) field: GlobalKey(),
  };
  bool _useFeetAndInches = false;
  late final AppLifecycleListener _lifecycle;
  IntakeFormWorkspace? _workspace;
  IntakeFormWorkspace? _newerWorkspace;
  String? _packageName;
  String? _requestId;
  String? _loadError;
  String? _writeError;
  bool _checking = true;
  bool _saving = false;
  bool _leaving = false;
  bool _draftSaveFailed = false;
  Timer? _draftSaveTimer;
  Future<bool>? _draftSaveRequest;
  ClientJourneyStep _step = ClientJourneyStep.about;
  bool _editingReviewSection = false;
  ClientProfileFieldError? _profileError;
  bool? _showValidation;

  ClientDetailsController get _controller =>
      ref.read(clientDetailsControllerProvider(widget.clientId));
  bool get _journey => widget.onFinishJourney != null;
  Iterable<IntakeStep> get _sections => _journey
      ? ClientJourneyStep.values.map((step) => step.section).nonNulls
      : IntakeStep.values;
  int? get _age => ageFromBirthDate(_birthDate.text.trim(), DateTime.now());
  ClientProfileFields get _profileFields => (
    fullName: _name.text.trim(),
    birthDate: _birthDate.text.trim(),
    contactEmail: _email.text.trim(),
    phone: _phone.text.trim(),
    gender: _gender,
  );
  bool get _profileDirty =>
      _profile != null &&
      (_profile!.fields != _profileFields ||
          _profile!.guardianConfirmed != _guardianConfirmed);
  Map<IntakeField, String> get _answers => {
    for (final entry in _controllers.entries)
      if (entry.value.text.trim().isNotEmpty)
        entry.key: entry.value.text.trim(),
  };
  TextEditingController get _height => _controllers[IntakeField.height]!;
  bool get _hasInvalidHeightParts =>
      _useFeetAndInches &&
      (_heightFeet.text.trim().isNotEmpty ||
          _heightInches.text.trim().isNotEmpty) &&
      _height.text.isEmpty;
  bool get _hasEdits =>
      _workspace != null &&
      (_hasInvalidHeightParts ||
          !mapEquals(_healthAnswers(_workspace!.answers), _answers));

  bool get _canSaveDraft =>
      _workspace?.profileReady != null &&
      _newerWorkspace == null &&
      _loadError == null &&
      !_checking &&
      !_saving &&
      _hasEdits &&
      !IntakeStep.values.any((step) => _stepHasErrors(step, complete: false));

  bool get _canAutoSave => _workspace?.profileReady == true && _canSaveDraft;

  bool get _protectDraftOnExit => _profileDirty || _hasEdits;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (!_saving && !_checking && _draftSaveRequest == null) {
          unawaited(_load());
        }
      },
      onHide: () => unawaited(_autoSaveDraft()),
    );
    unawaited(_load());
  }

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    _lifecycle.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _name.dispose();
    _birthDate.dispose();
    _email.dispose();
    _phone.dispose();
    _heightFeet.dispose();
    _heightInches.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _draftSaveTimer?.cancel();
    setState(() {
      _checking = true;
      _loadError = null;
    });
    try {
      final controller = _controller;
      final profile = _profile ?? await controller.loadProfile();
      if (!mounted) return;
      final fresh = await controller.loadWorkspace();
      if (!mounted) return;
      final defaults = _workspace == null
          ? await controller.startingMeasurements(fresh)
          : const <IntakeField, String>{};
      if (!mounted) return;
      setState(() {
        if (_profile == null) _applyProfile(profile);
        final previous = _workspace;
        if (previous != null &&
            _hasEdits &&
            (_hasInvalidHeightParts ||
                !mapEquals(_healthAnswers(fresh.answers), _answers))) {
          if (previous.version != fresh.version ||
              previous.draftRevision != fresh.draftRevision) {
            _newerWorkspace = fresh;
          } else {
            _workspace = fresh;
            _newerWorkspace = null;
          }
        } else {
          _applyWorkspace(fresh);
          if (defaults.isNotEmpty) {
            _writeAnswers({...defaults, ...fresh.answers});
          }
          if (_journey &&
              previous == null &&
              fresh.profileReady == true &&
              profile.fields.birthDate.isNotEmpty &&
              (fresh.draftRevision > 0 || fresh.latest != null)) {
            _step = ClientJourneyStep.values.firstWhere(
              (step) =>
                  step.section != null &&
                  _stepHasErrors(step.section!, complete: true),
              orElse: () => ClientJourneyStep.review,
            );
          }
        }
        _checking = false;
      });
      unawaited(_resolvePackageName());
      _scheduleDraftSave();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (_accessDenied(error)) _forgetIntake();
        _checking = false;
        _loadError = _errorMessage(error);
      });
    }
  }

  /// Shows the selected program name instead of its internal id. The answer
  /// itself stays in the existing package_choice field for submission.
  Future<void> _resolvePackageName() async {
    if (_packageName != null || _workspace == null) return;
    try {
      final package = await _controller.currentPackage();
      if (!mounted || package == null) return;
      final control = _controllers[IntakeField.packageChoice]!;
      final current = control.text.trim();
      final name = package.name;
      final looksInternal =
          current.isEmpty ||
          current.toLowerCase() == package.id.toLowerCase() ||
          RegExp(r'^\d+$').hasMatch(current);
      if (!looksInternal && current != name) return;
      if (current == name) {
        setState(() => _packageName = name);
        return;
      }
      control.text = name;
      setState(() => _packageName = name);
      _answerChanged(IntakeField.packageChoice);
    } on Object {
      // Package lookup is optional; the saved answer remains editable.
    }
  }

  void _applyProfile(ClientProfile profile) {
    _profile = profile;
    final fields = profile.fields;
    _name.text = fields.fullName;
    _birthDate.text = fields.birthDate;
    _email.text = fields.contactEmail;
    _phone.text = fields.phone;
    _gender = fields.gender;
    _guardianConfirmed = profile.guardianConfirmed;
  }

  Map<IntakeField, String> _healthAnswers(Map<IntakeField, String> answers) => {
    for (final entry in answers.entries)
      if (entry.value.trim().isNotEmpty) entry.key: entry.value,
  };

  void _profileChanged(ClientProfileField field) {
    setState(() {
      _writeError = null;
      if (_profileError?.field == field) _profileError = null;
    });
  }

  void _birthDateChanged(String value) {
    _profileChanged(ClientProfileField.birthDate);
    if (_age case final age? when age < 18) {
      final date = value.trim();
      if (_guardianPromptedFor != date) {
        _guardianPromptedFor = date;
        unawaited(_confirmGuardian());
      }
    }
  }

  Future<bool> _confirmGuardian() async {
    if (_guardianConfirmed || _age == null || _age! >= 18) return true;
    if (_guardianDialogOpen) return false;
    setState(() => _guardianDialogOpen = true);
    final confirmed = await showProfileGuardianConsent(context);
    if (!mounted) return false;
    setState(() {
      _guardianDialogOpen = false;
      if (confirmed) _guardianConfirmed = true;
    });
    return confirmed;
  }

  ClientProfileFieldError? _profileValidation({
    required bool requireBirthDate,
  }) {
    final fields = _profileFields;
    if (fields.fullName.isEmpty) {
      return (field: ClientProfileField.name, message: 'Enter your full name.');
    }
    if (requireBirthDate && fields.birthDate.isEmpty) {
      return (
        field: ClientProfileField.birthDate,
        message: 'Enter your date of birth.',
      );
    }
    if ((fields.birthDate.isNotEmpty ||
            _profile!.fields.birthDate.isNotEmpty) &&
        _age == null) {
      return (
        field: ClientProfileField.birthDate,
        message: 'Enter a valid date of birth in YYYY-MM-DD format.',
      );
    }
    final email = fields.contactEmail;
    final phone = fields.phone;
    if (email.isNotEmpty &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return (
        field: ClientProfileField.email,
        message: 'Enter a valid contact email.',
      );
    }
    if (phone.isNotEmpty &&
        (!RegExp(r'^\+?[0-9 ().-]+$').hasMatch(phone) ||
            !RegExp(r'^\d{7,15}$')
                .hasMatch(phone.replaceAll(RegExp(r'\D'), '')))) {
      return (
        field: ClientProfileField.phone,
        message: 'Enter a phone number with 7 to 15 digits.',
      );
    }
    return null;
  }

  Future<bool> _saveProfile({required bool requireBirthDate}) async {
    final error = _profileValidation(requireBirthDate: requireBirthDate);
    if (error != null) {
      setState(() {
        if (_journey) {
          _editingReviewSection |= _step == ClientJourneyStep.review;
          _step = ClientJourneyStep.about;
        }
        _profileError = error;
      });
      _scrollTo(_profileFieldKeys[error.field]!);
      return false;
    }
    FocusScope.of(context).unfocus();
    if (!await _confirmGuardian() || !mounted) return false;
    if (!_profileDirty) return true;
    final controller = _controller;
    final previousGender = _profile!.fields.gender;
    final saved = await controller.saveProfile(
      _profileFields,
      guardianConfirmed: _guardianConfirmed,
      updateGender: previousGender != _gender,
    );
    if (!mounted) return false;
    setState(() => _applyProfile(saved));
    return true;
  }

  void _applyWorkspace(IntakeFormWorkspace workspace) {
    _workspace = workspace;
    _newerWorkspace = null;
    _requestId = null;
    _writeError = null;
    _draftSaveFailed = false;
    _writeAnswers(workspace.answers);
  }

  void _writeAnswers(Map<IntakeField, String> answers) {
    for (final entry in _controllers.entries) {
      final value = answers[entry.key] ?? '';
      if (entry.value.text != value) entry.value.text = value;
    }
    if (_useFeetAndInches) _showHeightInFeetAndInches();
  }

  void _showHeightInFeetAndInches() {
    final parts = heightInFeetAndInches(_height.text.trim());
    _heightFeet.text = parts.feet;
    _heightInches.text = parts.inches.replaceFirst(RegExp(r'\.0$'), '');
  }

  void _chooseHeightUnits(bool useFeetAndInches) {
    if (useFeetAndInches == _useFeetAndInches) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _useFeetAndInches = useFeetAndInches;
      if (useFeetAndInches) _showHeightInFeetAndInches();
      _writeError = null;
    });
  }

  void _changeHeightParts() {
    _height.text =
        heightInCentimeters(
          _heightFeet.text.trim(),
          _heightInches.text.trim(),
        ) ??
        '';
    _answerChanged(IntakeField.height);
  }

  void _forgetIntake() {
    _workspace = null;
    _profile = null;
    _name.clear();
    _birthDate.clear();
    _email.clear();
    _phone.clear();
    _gender = '';
    _guardianConfirmed = false;
    _guardianPromptedFor = null;
    _packageName = null;
    _newerWorkspace = null;
    _requestId = null;
    _writeAnswers({});
  }

  void _resolveNewerWorkspace({required bool keepEdits}) {
    final latest = _newerWorkspace!;
    final original = _healthAnswers(_workspace!.answers);
    final edited = _answers;
    final keepHeightParts =
        _useFeetAndInches &&
        (_hasInvalidHeightParts ||
            edited[IntakeField.height] != original[IntakeField.height]);
    final heightParts = (_heightFeet.text, _heightInches.text);
    setState(() {
      _applyWorkspace(latest);
      if (keepEdits) {
        _writeAnswers({
          for (final field in IntakeField.values)
            if (edited[field] != original[field])
              field: edited[field] ?? ''
            else if (latest.answers.containsKey(field))
              field: latest.answers[field]!,
        });
        if (keepHeightParts) {
          _heightFeet.text = heightParts.$1;
          _heightInches.text = heightParts.$2;
        }
      }
    });
    if (keepEdits) _scheduleDraftSave();
  }

  void _answerChanged(IntakeField field) {
    setState(() {
      _requestId = null;
      _writeError = null;
      _draftSaveFailed = false;
    });
    _scheduleDraftSave();
  }

  void _scheduleDraftSave() {
    _draftSaveTimer?.cancel();
    if (_canAutoSave && _draftSaveRequest == null) {
      _draftSaveTimer = Timer(
        _draftSaveDelay,
        () => unawaited(_autoSaveDraft()),
      );
    }
  }

  Future<void> _autoSaveDraft() async {
    _draftSaveTimer?.cancel();
    if (!_canAutoSave || _draftSaveRequest != null) return;

    final snapshot = _answers;
    final request = _save(submit: false, automatic: true);
    setState(() {
      _draftSaveRequest = request;
    });
    await request;
    if (!mounted) return;
    setState(() => _draftSaveRequest = null);

    // An edit made while the request was in flight needs the new revision.
    if (!mapEquals(snapshot, _answers)) _scheduleDraftSave();
  }

  String? _fieldError(IntakeField field, {required bool complete}) {
    final value = _controllers[field]!.text.trim();
    if (field == IntakeField.height && _useFeetAndInches) {
      if (_hasInvalidHeightParts) {
        return 'Use whole feet and inches under 12.';
      }
      if (value.isEmpty) return complete ? 'Height is required.' : null;
      if (field.measurement(value) == null) {
        final (min, max) = field.range!;
        return 'Height must be $min–$max cm.';
      }
    }
    return validateIntakeField(field, value, complete: complete);
  }

  bool _stepHasErrors(IntakeStep step, {required bool complete}) => step.fields
      .any((field) => _fieldError(field, complete: complete) != null);

  void _showErrors(IntakeStep step, {required bool complete}) {
    setState(() {
      if (_journey) {
        _editingReviewSection |= _step == ClientJourneyStep.review;
        _step = ClientJourneyStep.values.firstWhere(
          (item) => item.section == step,
        );
      }
      _showValidation = complete;
      _writeError = 'Check the highlighted fields.';
    });
    final field = step.fields.firstWhere(
      (field) => _fieldError(field, complete: complete) != null,
    );
    _scrollTo(_healthFieldKeys[field]!);
  }

  void _scrollTo(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (key.currentContext case final section?) {
        unawaited(
          Scrollable.ensureVisible(
            section,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  void _goToStep(ClientJourneyStep step, {bool fromReview = false}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _editingReviewSection = fromReview;
      _showValidation = null;
      _profileError = null;
      _writeError = null;
    });
  }

  Future<void> _next() async {
    final step = _step;
    if (step.section case final section?) {
      if (_stepHasErrors(section, complete: true)) {
        _showErrors(section, complete: true);
        return;
      }
      if (_hasEdits && !await _save(submit: false)) return;
    } else if (!await _saveDetails(aboutOnly: true)) {
      return;
    }
    if (mounted && _step == step) {
      _goToStep(
        _editingReviewSection
            ? ClientJourneyStep.review
            : ClientJourneyStep.values[step.index + 1],
      );
    }
  }

  Future<void> _finishJourney({required bool skipped}) async {
    if (widget.finishingJourney || _saving || _guardianDialogOpen) return;
    if (skipped) {
      await _leaveIntake(
        () => unawaited(widget.onFinishJourney!(skipped: true)),
      );
      return;
    }
    final shouldSubmit =
        _workspace!.latest == null ||
        _workspace!.draftRevision > 0 ||
        _hasEdits ||
        _profileDirty;
    if (shouldSubmit && !await _saveDetails(requireComplete: true)) return;
    if (!mounted) return;
    final heightCm = IntakeField.height.measurement(_height.text.trim());
    final weightKg = IntakeField.weight.measurement(
      _controllers[IntakeField.weight]!.text.trim(),
    );
    if (heightCm == null || weightKg == null) {
      _showErrors(IntakeStep.measurements, complete: true);
      return;
    }
    await widget.onFinishJourney!(
      skipped: false,
      heightCm: heightCm,
      weightKg: weightKg,
    );
  }

  Future<bool> _saveDetails({
    bool aboutOnly = false,
    bool requireComplete = false,
  }) async {
    if (_saving || _guardianDialogOpen) return false;
    _draftSaveTimer?.cancel();
    if (_draftSaveRequest case final request?) {
      await request;
      if (!mounted) return false;
    }
    if (_saving || _newerWorkspace != null) return false;
    final base = _workspace!;
    final hasHealthAnswers = _answers.isNotEmpty;
    final healthChanged = _hasEdits || base.draftRevision > 0;
    final complete = requireComplete || (base.latest != null && healthChanged);
    final validateHealth = !aboutOnly && (complete || healthChanged);
    if (validateHealth) {
      for (final section in _sections) {
        if (_stepHasErrors(section, complete: complete)) {
          _showErrors(section, complete: complete);
          return false;
        }
      }
    }
    setState(() {
      _saving = true;
      _writeError = null;
    });
    try {
      final dateRequired =
          aboutOnly || complete || (healthChanged && hasHealthAnswers);
      if (!await _saveProfile(requireBirthDate: dateRequired) || !mounted) {
        return false;
      }
      if (dateRequired && base.profileReady != true) {
        final ready = await _controller.refreshReadyWorkspace(base);
        if (!mounted) return false;
        setState(() => _workspace = ready);
      }
    } catch (error) {
      if (mounted) await _handleWriteError(error);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return false;
    if (aboutOnly) return true;

    final canSubmit =
        _workspace!.paymentVerified &&
        (complete ||
            (healthChanged &&
                IntakeStep.values.every(
                  (section) => !_stepHasErrors(section, complete: true),
                )));
    if (canSubmit) {
      if (!await _save(submit: true) || !mounted) return false;
    } else if (_hasEdits && (!await _save(submit: false) || !mounted)) {
      return false;
    }
    if (!_journey) {
      _announce(
        canSubmit || !healthChanged
            ? 'Profile updated'
            : 'Profile and health draft saved',
        onReviewSharing: canSubmit && GoRouter.maybeOf(context) != null
            ? () => context.push(AppRoutes.clientPrivacyPreferences)
            : null,
      );
    }
    return true;
  }

  Future<void> _leaveIntake(VoidCallback leave) async {
    if (_leaving || _saving || _guardianDialogOpen || widget.finishingJourney) {
      return;
    }
    if (!_protectDraftOnExit) {
      leave();
      return;
    }
    if (_checking) return;
    _leaving = true;
    try {
      if (!_profileDirty && _canAutoSave && _writeError == null) {
        if (await _save(submit: false) && mounted) leave();
        return;
      }

      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Unsaved changes'),
          content: const Text(
            'Stay here to save your changes, or leave and discard them.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard edits'),
            ),
          ],
        ),
      );
      if (mounted && discard == true) leave();
    } finally {
      _leaving = false;
    }
  }

  Future<bool> _save({required bool submit, bool automatic = false}) async {
    if (!automatic) {
      _draftSaveTimer?.cancel();
      if (_draftSaveRequest case final request?) {
        await request;
        if (!mounted) return false;
        _draftSaveTimer?.cancel();
      }
    }
    final base = _workspace;
    if (base == null || _checking || _saving || _newerWorkspace != null) {
      return false;
    }
    if (!submit && !_hasEdits) return true;
    for (final step in _sections) {
      if (_stepHasErrors(step, complete: submit)) {
        _showErrors(step, complete: submit);
        _scheduleDraftSave();
        return false;
      }
    }
    setState(() {
      if (!automatic) _saving = true;
      _writeError = null;
      _draftSaveFailed = false;
    });
    if (!automatic) FocusScope.of(context).unfocus();
    try {
      final ready = base.profileReady == true
          ? base
          : await _controller.refreshReadyWorkspace(base);
      if (!mounted) return false;
      final change = (
        answers: _answers,
        version: ready.version,
        draftRevision: ready.draftRevision,
      );
      final controller = _controller;
      final saved = await controller.saveAnswers(
        change,
        requestId: submit ? _requestId ??= controller.newRequestId() : null,
      );
      if (!mounted) return false;
      setState(() {
        if (automatic) {
          _workspace = saved;
        } else {
          _applyWorkspace(saved);
        }
      });
      return true;
    } catch (error) {
      if (mounted) await _handleWriteError(error, draft: !submit);
      return false;
    } finally {
      if (mounted && !automatic) setState(() => _saving = false);
    }
  }

  Future<void> _handleWriteError(Object error, {bool draft = false}) async {
    if (_accessDenied(error)) {
      setState(() {
        _forgetIntake();
        _loadError = _errorMessage(error);
      });
      return;
    }
    final conflict =
        error is ClientIntakeException &&
        error.failure == ClientIntakeFailure.conflict;
    setState(() {
      _writeError = _errorMessage(error);
      _draftSaveFailed = draft && !conflict;
    });
    if (conflict) await _load();
  }

  void _announce(String message, {VoidCallback? onReviewSharing}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: colors.surfaceContainerHigh,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colors.outlineVariant),
          ),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
          actionOverflowThreshold: 0.46,
          content: Row(
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                color: colors.primary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          action: onReviewSharing == null
              ? null
              : SnackBarAction(
                  label: 'Review sharing',
                  textColor: colors.primary,
                  onPressed: onReviewSharing,
                ),
          duration: const Duration(seconds: 5),
          persist: false,
        ),
      );
  }

  bool _accessDenied(Object error) =>
      error is ClientIntakeException &&
      (error.failure == ClientIntakeFailure.forbidden ||
          error.failure == ClientIntakeFailure.unauthorized);

  String _errorMessage(Object error) => switch (error) {
    ClientIntakeException(:final message) => message,
    AuthorizationFailure(:final message) => message,
    _ => 'Could not load or save your details. Please try again.',
  };

  @override
  Widget build(BuildContext context) {
    ref.watch(clientDetailsControllerProvider(widget.clientId));
    final backToOverview = widget.onBackToOverview;
    return PopScope<Object?>(
      canPop:
          backToOverview == null &&
          !_protectDraftOnExit &&
          !_saving &&
          !widget.finishingJourney,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (backToOverview != null) {
          unawaited(_leaveIntake(backToOverview));
        } else if (_protectDraftOnExit) {
          unawaited(_leaveIntake(() => Navigator.of(context).pop(result)));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_journey ? 'Health intake' : 'My profile'),
          automaticallyImplyLeading: !_journey,
          leading: backToOverview != null
              ? IconButton(
                  tooltip: 'Back to your journey',
                  icon: const BackButtonIcon(),
                  onPressed: _saving || widget.finishingJourney
                      ? null
                      : () => _leaveIntake(backToOverview),
                )
              : _journey && Navigator.canPop(context)
              ? IconButton(
                  tooltip: 'Close setup',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _saving || widget.finishingJourney
                      ? null
                      : () => Navigator.maybePop(context),
                )
              : null,
          actions: [
            if (!_journey &&
                _workspace?.latest != null &&
                !_checking &&
                !_saving &&
                _draftSaveRequest == null &&
                _loadError == null)
              IconButton(
                tooltip: 'Intake history',
                onPressed: () async {
                  await context.pushNamed(AppRoutes.ownIntakeHistoryName);
                  if (mounted) await _load();
                },
                icon: const Icon(Icons.history),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: LayoutBuilder(
                builder: (layoutContext, constraints) => _buildBody(
                  layoutContext,
                  constraints,
                  keyboardOpen: MediaQuery.viewInsetsOf(context).bottom > 0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    BoxConstraints constraints, {
    required bool keyboardOpen,
  }) {
    if (_checking) return const Center(child: CircularProgressIndicator());
    if (_loadError case final message?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.journeyError ?? message, textAlign: TextAlign.center),
              TextButton(onPressed: _load, child: const Text('Try again')),
              if (_journey)
                TextButton(
                  onPressed: widget.finishingJourney
                      ? null
                      : () => _finishJourney(skipped: true),
                  child: const Text('Do it later'),
                ),
            ],
          ),
        ),
      );
    }
    final workspace = _workspace!;
    final latest = workspace.latest;
    final editing = !_journey;
    final pending = latest?.status == ClientIntakeStatus.informationRequested;
    final enabled =
        !_saving &&
        !widget.finishingJourney &&
        !_guardianDialogOpen &&
        _newerWorkspace == null;
    final (statusText, statusIcon) = switch ((
      workspace.profileReady,
      _draftSaveRequest != null,
      _hasEdits,
      workspace.draftRevision > 0,
    )) {
      (_, true, _, _) => ('Saving draft…', Icons.sync_rounded),
      (false, _, _, _) => (
        'Confirm your date of birth to enable autosave.',
        Icons.calendar_month_outlined,
      ),
      (null, _, _, _) => ('Autosave unavailable', Icons.cloud_off_outlined),
      (_, _, true, _) => ('Unsaved answers', Icons.edit_outlined),
      (_, _, _, true) => ('Draft saved', Icons.cloud_done_outlined),
      _ => ('Autosave on', Icons.cloud_outlined),
    };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final autosaveStatus = Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(statusIcon, size: 16, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              statusText,
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
    final writeFeedback = <Widget>[
      if ((_writeError ?? widget.journeyError) case final error?)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ),
      if (_draftSaveFailed && enabled && _hasEdits)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => _save(submit: false),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry autosave'),
          ),
        ),
      if ((_saving || widget.finishingJourney) &&
          (ModalRoute.isCurrentOf(context) ?? true))
        const LinearProgressIndicator(),
    ];
    final lastStep = _step == ClientJourneyStep.review;
    final paid = _workspace!.paymentVerified;
    final primaryAction = FilledButton.icon(
      onPressed: !enabled
          ? null
          : editing
          ? _saveDetails
          : lastStep
          ? () => _finishJourney(skipped: false)
          : _next,
      icon: Icon(
        editing || lastStep ? Icons.check_rounded : Icons.arrow_forward_rounded,
      ),
      iconAlignment: IconAlignment.end,
      label: Text(
        editing
            ? 'Save profile'
            : lastStep
            ? (paid ? 'Finish health intake' : 'Save intake draft')
            : _editingReviewSection
            ? 'Return to review'
            : 'Next',
      ),
    );
    final backAction =
        !editing && (_step != ClientJourneyStep.about || _editingReviewSection)
        ? OutlinedButton(
            onPressed: enabled
                ? () => _goToStep(
                    _editingReviewSection
                        ? ClientJourneyStep.review
                        : ClientJourneyStep.values[_step.index - 1],
                  )
                : null,
            child: const Text('Back'),
          )
        : null;
    final textSize = MediaQuery.textScalerOf(context).scale(16);
    final heightInches = _heightInches.text.trim();
    final stackActions =
        backAction != null && constraints.maxWidth - 40 < textSize * 19;
    final pinActions = !keyboardOpen && constraints.maxHeight >= textSize * 24;
    final actions = [
      ...writeFeedback,
      if (!editing && lastStep && !paid)
        const Text(
          'You can submit your intake after your payment is verified.',
        ),
      if (editing || _step.section != null) autosaveStatus,
      const SizedBox(height: 10),
      if (backAction == null)
        primaryAction
      else if (stackActions) ...[
        primaryAction,
        const SizedBox(height: 8),
        backAction,
      ] else
        Row(
          spacing: 12,
          children: [
            backAction,
            Expanded(child: primaryAction),
          ],
        ),
      if (!editing)
        TextButton(
          onPressed: enabled ? () => _finishJourney(skipped: true) : null,
          child: const Text('Do it later'),
        ),
    ];
    final form = Form(
      autovalidateMode: _showValidation == null
          ? AutovalidateMode.disabled
          : AutovalidateMode.always,
      child: SingleChildScrollView(
        key: ValueKey(editing ? 'edit-profile' : _step),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!editing && !pinActions) ...[
              ClientJourneyProgress(step: _step),
              const SizedBox(height: 22),
            ],
            if (editing && pending)
              Card(
                child: ListTile(
                  title: Text('Pending information'),
                  subtitle: latest?.reviewNote == null
                      ? null
                      : Text(latest!.reviewNote!),
                ),
              ),
            if (_newerWorkspace != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'The saved intake changed while you were editing.',
                      ),
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: () =>
                                _resolveNewerWorkspace(keepEdits: false),
                            child: const Text('Use saved answers'),
                          ),
                          TextButton(
                            onPressed: () =>
                                _resolveNewerWorkspace(keepEdits: true),
                            child: const Text('Keep my edits'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (editing || _step == ClientJourneyStep.about)
              ClientProfileFormFields(
                key: const ValueKey('client_profile_fields'),
                journey: _journey,
                signInEmail: _profile!.account.email,
                name: _name,
                birthDate: _birthDate,
                email: _email,
                phone: _phone,
                gender: _gender,
                age: _age,
                guardianConfirmed: _guardianConfirmed,
                enabled: enabled,
                onChanged: _profileChanged,
                onBirthDateChanged: _birthDateChanged,
                fieldKeys: _profileFieldKeys,
                fieldError: _profileError,
                onGenderChanged: (gender) => setState(() {
                  _gender = gender;
                  _writeError = null;
                }),
              ),
            if (!editing && _step == ClientJourneyStep.review)
              ClientJourneyReview(
                answers: _answers,
                heightInImperial: _useFeetAndInches
                    ? "${_heightFeet.text.trim()} ft ${heightInches.isEmpty ? '0' : heightInches} in"
                    : null,
                personalDetails: [
                  _profileFields.fullName,
                  if (_age case final age?)
                    '${_profileFields.birthDate} · Age $age',
                  if (_gender.isNotEmpty) _gender,
                  _profileFields.contactEmail.isNotEmpty
                      ? _profileFields.contactEmail
                      : _profile!.account.email,
                  if (_profileFields.phone.isNotEmpty) _profileFields.phone,
                ].where((value) => value.isNotEmpty).join('\n'),
                onEdit: enabled
                    ? (step) => _goToStep(step, fromReview: true)
                    : null,
              ),
            for (final step in editing ? IntakeStep.values : [?_step.section])
              Column(
                key: ValueKey(step),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (editing) ...[
                    Divider(height: 26, color: colors.outlineVariant),
                    const SizedBox(height: 12),
                  ],
                  IntakeSectionHeading(step: step, showDescription: !editing),
                  const SizedBox(height: 18),
                  _buildFields(step, enabled: enabled),
                ],
              ),
            if (!pinActions) ...[const SizedBox(height: 12), ...actions],
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!editing && pinActions)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
            child: ClientJourneyProgress(step: _step),
          ),
        // Keep the form mounted when the keyboard moves the footer inline.
        Expanded(key: const ValueKey('client_details_form'), child: form),
        if (pinActions)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: actions,
            ),
          ),
      ],
    );
  }

  Widget _buildFields(IntakeStep step, {required bool enabled}) =>
      IntakeFormFields(
        step: step,
        controllers: _controllers,
        enabled: enabled,
        age: _age,
        packageName: _packageName,
        onChanged: _answerChanged,
        validator: (field) =>
            _fieldError(field, complete: _showValidation == true),
        fieldKeys: _healthFieldKeys,
        heightInput: IntakeHeightInput(
          centimeters: _height,
          feet: _heightFeet,
          inches: _heightInches,
          useFeetAndInches: _useFeetAndInches,
          enabled: enabled,
          onUnitsChanged: _chooseHeightUnits,
          onCentimetersChanged: () => _answerChanged(IntakeField.height),
          onFeetAndInchesChanged: _changeHeightParts,
          validator: () => _fieldError(
            IntakeField.height,
            complete: _showValidation == true,
          ),
        ),
      );
}
