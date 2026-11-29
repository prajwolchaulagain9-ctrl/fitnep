import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/routes/app_routes.dart';
import '../../../authorization/model/authorization_repository.dart';
import '../../../authorization/model/account.dart';
import '../../../onboarding/view_model/client_onboarding_providers.dart';
import '../../model/client_intake_remote_datasource.dart';
import '../../model/intake_workspace_repository.dart';
import '../../model/client_intake.dart';
import '../../model/client_intake_form.dart';
import '../../view_model/client_intake_controller.dart';
import '../widgets/intake_form_fields.dart';
import '../widgets/intake_birth_date_dialog.dart';

class IntakeEditorPage extends ConsumerStatefulWidget {
  const IntakeEditorPage({super.key, required this.clientId});

  final String clientId;

  @override
  ConsumerState<IntakeEditorPage> createState() => _IntakeEditorPageState();
}

class _IntakeEditorPageState extends ConsumerState<IntakeEditorPage> {
  static const _draftSaveDelay = Duration(milliseconds: 650);

  final _controllers = {
    for (final field in IntakeField.values) field: TextEditingController(),
  };
  final _heightFeet = TextEditingController();
  final _heightInches = TextEditingController();
  final _sectionKeys = {
    for (final step in IntakeStep.values) step: GlobalKey(),
  };
  bool _useFeetAndInches = false;
  late final AppLifecycleListener _lifecycle;
  IntakeFormWorkspace? _workspace;
  IntakeFormWorkspace? _newerWorkspace;
  String? _requestId;
  String? _loadError;
  String? _writeError;
  bool _checking = true;
  bool _saving = false;
  bool _leaving = false;
  bool _birthDatePromptShown = false;
  bool _draftSaveFailed = false;
  Timer? _draftSaveTimer;
  Future<bool>? _draftSaveRequest;
  IntakeStep _step = IntakeStep.measurements;
  bool? _showValidation;

  IntakeWorkspaceRepository get _repository =>
      ref.read(intakeWorkspaceRepositoryProvider);
  bool get _hasSubmittedIntake => _workspace?.latest != null;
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
      (_hasInvalidHeightParts || !mapEquals(_workspace!.answers, _answers));

  bool get _canSaveDraft =>
      _workspace?.profileReady != null &&
      _newerWorkspace == null &&
      _loadError == null &&
      !_checking &&
      !_saving &&
      _hasEdits &&
      !IntakeStep.values.any((step) => _stepHasErrors(step, complete: false));

  bool get _canAutoSave => _workspace?.profileReady == true && _canSaveDraft;

  bool get _protectDraftOnExit =>
      _hasEdits && (_workspace?.profileReady != false || _birthDatePromptShown);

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
      final fresh = await _repository.load(widget.clientId);
      if (!mounted) return;
      final defaults =
          _workspace == null && fresh.version == 0 && fresh.draftRevision == 0
          ? await _startingMeasurements()
          : const <IntakeField, String>{};
      if (!mounted) return;
      setState(() {
        final previous = _workspace;
        if (previous != null &&
            _hasEdits &&
            (_hasInvalidHeightParts || !mapEquals(fresh.answers, _answers))) {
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
          if (previous == null &&
              fresh.latest == null &&
              fresh.draftRevision > 0) {
            _step = IntakeStep.values.firstWhere(
              (step) => _stepHasErrors(step, complete: true),
              orElse: () => IntakeStep.food,
            );
          }
        }
        _checking = false;
      });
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

  Future<Map<IntakeField, String>> _startingMeasurements() async {
    try {
      final progress = await ref.read(
        clientOnboardingProgressProvider(widget.clientId).future,
      );
      return {
        if (progress.heightCm case final height?)
          IntakeField.height: height.toString(),
        if (progress.weightKg case final weight?)
          IntakeField.weight: weight.toString(),
      };
    } catch (_) {
      // Profile defaults are optional. The intake can still be edited.
    }
    return const {};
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
    _heightInches.text = parts.inches;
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
    _newerWorkspace = null;
    _requestId = null;
    _writeAnswers({});
  }

  void _resolveNewerWorkspace({required bool keepEdits}) {
    final latest = _newerWorkspace!;
    final original = _workspace!.answers;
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
      if (!_hasSubmittedIntake) _step = step;
      _showValidation = complete;
      _writeError = 'Check the highlighted fields.';
    });
    if (_hasSubmittedIntake) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final section = _sectionKeys[step]?.currentContext;
        if (section != null) {
          unawaited(
            Scrollable.ensureVisible(
              section,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            ),
          );
        }
      });
    }
  }

  void _goToStep(IntakeStep step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _showValidation = null;
      _writeError = null;
    });
  }

  Future<void> _next() async {
    if (_stepHasErrors(_step, complete: true)) {
      _showErrors(_step, complete: true);
      return;
    }
    final next = IntakeStep.values[_step.index + 1];
    if (!_hasEdits || await _save(submit: false)) {
      if (mounted) _goToStep(next);
    }
  }

  Future<void> _leaveIntake(Object? result) async {
    if (_leaving || _saving || _checking) return;
    _leaving = true;
    try {
      if (_canAutoSave && _writeError == null) {
        if (await _save(submit: false) && mounted) {
          Navigator.of(context).pop(result);
        }
        return;
      }

      final canSave = _canSaveDraft;
      final needsBirthDate = _workspace?.profileReady == false;
      final choice = await showDialog<_LeaveIntakeChoice>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Unsaved intake changes'),
          content: Text(
            canSave && needsBirthDate
                ? 'Confirm your date of birth to keep this draft.'
                : 'You can keep editing or leave without these changes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(_LeaveIntakeChoice.discard),
              child: const Text('Discard edits'),
            ),
            if (canSave)
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pop(_LeaveIntakeChoice.save),
                child: Text(
                  needsBirthDate ? 'Confirm date of birth' : 'Save draft',
                ),
              ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == _LeaveIntakeChoice.save && !await _save(submit: false)) {
        return;
      }
      if (mounted) Navigator.of(context).pop(result);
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
    for (final step in IntakeStep.values) {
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
      final ready = automatic ? base : await _prepareProfileForSave(base);
      if (!mounted || ready == null) return false;
      final change = (
        answers: _answers,
        version: ready.version,
        draftRevision: ready.draftRevision,
      );
      final saved = submit
          ? await _repository.submit(
              widget.clientId,
              change,
              _requestId ??= _newRequestId(),
            )
          : await _repository.saveDraft(widget.clientId, change);
      if (!mounted) return false;
      setState(() {
        if (automatic) {
          _workspace = saved;
        } else {
          _applyWorkspace(saved);
        }
      });
      if (submit) ref.invalidate(ownClientIntakeProvider(widget.clientId));
      if (submit) {
        final router = GoRouter.maybeOf(context);
        _announce(
          base.latest == null ? 'Intake submitted' : 'Intake updated',
          onReviewSharing: router == null
              ? null
              : () => router.push(AppRoutes.clientPrivacyPreferences),
        );
      }
      return true;
    } catch (error) {
      if (!mounted) return false;
      if (_accessDenied(error)) {
        setState(() {
          _forgetIntake();
          _loadError = _errorMessage(error);
        });
      } else {
        final conflict =
            error is ClientIntakeException &&
            error.failure == ClientIntakeFailure.conflict;
        setState(() {
          _writeError = _errorMessage(error);
          _draftSaveFailed = !submit && !conflict;
        });
        if (conflict) await _load();
      }
      return false;
    } finally {
      if (mounted && !automatic) setState(() => _saving = false);
    }
  }

  Future<IntakeFormWorkspace?> _prepareProfileForSave(
    IntakeFormWorkspace workspace,
  ) async {
    if (workspace.profileReady == true) return workspace;
    if (workspace.profileReady == null) {
      throw const ClientIntakeException(
        ClientIntakeFailure.server,
        'FitNEP’s server needs an update before it can save this form.',
      );
    }

    final repository = ref.read(authorizationRepositoryProvider);
    final result = await repository.request('profile/me');
    if (!mounted) return null;
    final profile = result['account'];
    if (profile is! Map || profile['id'] != widget.clientId) {
      throw const ClientIntakeException(
        ClientIntakeFailure.unauthorized,
        'Your session ended. Please sign in again.',
      );
    }
    _birthDatePromptShown = true;
    final details = await showDialog<IntakeBirthDateDetails>(
      context: context,
      builder: (_) => IntakeBirthDateDialog(
        initialDate: profile['date_of_birth'] as String? ?? '',
        guardianConfirmed: profile['guardian_consent_confirmed'] == true,
      ),
    );
    if (!mounted || details == null) return null;
    await repository.request(
      'profile/me',
      method: 'PATCH',
      data: {
        'expected_client_id': widget.clientId,
        'date_of_birth': details.date,
        'guardian_consent_confirmed': details.guardianConfirmed,
      },
    );
    if (!mounted) return null;
    final fresh = await _repository.load(widget.clientId);
    if (!mounted) return null;
    if (fresh.version != workspace.version ||
        fresh.draftRevision != workspace.draftRevision) {
      throw const ClientIntakeException(
        ClientIntakeFailure.conflict,
        'Your saved intake changed. Review the latest answers and try again.',
      );
    }
    if (fresh.profileReady != true) {
      throw const ClientIntakeException(
        ClientIntakeFailure.server,
        'FitNEP could not confirm your date of birth. Please try again.',
      );
    }
    setState(() => _workspace = fresh);
    return fresh;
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
    _ => 'Could not open your intake. Please try again.',
  };

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_protectDraftOnExit && !_saving,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && _protectDraftOnExit) unawaited(_leaveIntake(result));
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _hasSubmittedIntake ? 'Edit health information' : 'Health intake',
        ),
        actions: [
          if (_hasSubmittedIntake &&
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
              Text(message, textAlign: TextAlign.center),
              TextButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    final workspace = _workspace!;
    final latest = workspace.latest;
    final editing = latest != null;
    final pending = latest?.status == ClientIntakeStatus.informationRequested;
    final enabled = !_saving && _newerWorkspace == null;
    final canSubmit =
        enabled && (latest == null || workspace.draftRevision > 0 || _hasEdits);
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
      (_, _, true, _) => ('Unsaved changes', Icons.edit_outlined),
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
      if (_writeError case final error?)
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
      if (_saving && (ModalRoute.isCurrentOf(context) ?? true))
        const LinearProgressIndicator(),
    ];
    final lastStep = _step == IntakeStep.food;
    final primaryAction = FilledButton.icon(
      onPressed: editing || lastStep
          ? (canSubmit ? () => _save(submit: true) : null)
          : (enabled ? _next : null),
      icon: Icon(
        editing || lastStep ? Icons.check_rounded : Icons.arrow_forward_rounded,
      ),
      iconAlignment: IconAlignment.end,
      label: Text(
        editing
            ? 'Save changes'
            : lastStep
            ? 'Submit intake'
            : 'Next',
      ),
    );
    final minPinnedHeight = MediaQuery.textScalerOf(context).scale(16) * 24;
    final pinActions =
        !keyboardOpen && constraints.maxHeight >= minPinnedHeight;
    final actions = [
      ...writeFeedback,
      autosaveStatus,
      const SizedBox(height: 10),
      Row(
        children: [
          if (!editing && _step != IntakeStep.measurements) ...[
            OutlinedButton(
              onPressed: enabled
                  ? () => _goToStep(IntakeStep.values[_step.index - 1])
                  : null,
              child: const Text('Back'),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(child: primaryAction),
        ],
      ),
    ];
    final form = Form(
      autovalidateMode: _showValidation == null
          ? AutovalidateMode.disabled
          : AutovalidateMode.always,
      child: SingleChildScrollView(
        key: ValueKey(editing ? 'edit-intake' : _step),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!editing) ...[
              _IntakeProgress(step: _step),
              const SizedBox(height: 22),
            ],
            if (latest != null)
              Card(
                child: ListTile(
                  title: Text(
                    pending
                        ? 'Pending information'
                        : 'Submitted version ${latest.version}',
                  ),
                  subtitle: pending && latest.reviewNote != null
                      ? Text(latest.reviewNote!)
                      : null,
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
            for (final step in editing ? IntakeStep.values : [_step])
              Column(
                key: editing ? _sectionKeys[step] : null,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (editing) ...[
                    if (step != IntakeStep.measurements)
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
    if (!pinActions) return form;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: form),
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
        onChanged: _answerChanged,
        validator: (field) =>
            _fieldError(field, complete: _showValidation == true),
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

enum _LeaveIntakeChoice { save, discard }

class _IntakeProgress extends StatelessWidget {
  const _IntakeProgress({required this.step});

  final IntakeStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final steps = IntakeStep.values;
    final current = step.index + 1;
    return Semantics(
      label: 'Health intake progress',
      value: '$current of ${steps.length} steps',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step $current of ${steps.length}',
            style: theme.textTheme.labelLarge?.copyWith(color: colors.primary),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 6,
            children: [
              for (final item in steps)
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: item.index <= step.index
                          ? colors.primary
                          : colors.outlineVariant,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

String _newRequestId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
