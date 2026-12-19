import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../model/authorization/account.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../repo/health_assessment/intake_workspace_repository.dart';
import '../../../repo/health_assessment/intake_draft_checkpoint_store.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../viewmodel/health_assessment/client_details_controller.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../widgets/intake_form_fields.dart';
import '../widgets/intake_birth_date_dialog.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/top_back_button.dart';

class IntakeEditorPage extends ConsumerStatefulWidget {
  const IntakeEditorPage({
    super.key,
    required this.clientId,
    this.bmiCheckIn = false,
    this.returnToProgress = false,
  });

  final String clientId;
  final bool bmiCheckIn;
  final bool returnToProgress;

  @override
  ConsumerState<IntakeEditorPage> createState() => _IntakeEditorPageState();
}

class _IntakeEditorPageState extends ConsumerState<IntakeEditorPage> {
  final _controllers = {
    for (final field in IntakeField.values) field: TextEditingController(),
  };
  final _heightFeet = TextEditingController();
  final _heightInches = TextEditingController();
  bool _useFeetAndInches = false;
  late final AppLifecycleListener _lifecycle;
  late final IntakeDraftCheckpointStore _checkpoints;
  Timer? _draftTimer;
  Future<void>? _draftRequest;
  Map<IntakeField, String>? _syncingAnswers;
  bool _checkpointFailed = false;
  int _checkpointWrite = 0;
  IntakeFormWorkspace? _workspace;
  IntakeFormWorkspace? _newerWorkspace;
  String? _requestId;
  String? _loadError;
  String? _writeError;
  bool _checking = false;
  bool _saving = false;
  IntakeStep _step = IntakeStep.measurements;
  bool? _showValidation;
  String? _packageName;

  IntakeWorkspaceRepository get _repository =>
      ref.read(intakeWorkspaceRepositoryProvider);
  Map<IntakeField, String> get _answers => {
    for (final entry in _controllers.entries)
      if (entry.value.text.trim().isNotEmpty)
        entry.key: entry.value.text.trim(),
  };
  TextEditingController get _height => _controllers[IntakeField.height]!;
  IntakeHeightDraft? get _imperialHeight => _useFeetAndInches
      ? (
          centimeters: _height.text.trim(),
          feet: _heightFeet.text,
          inches: _heightInches.text,
        )
      : null;
  bool get _hasIncompleteHeight =>
      _useFeetAndInches &&
      _height.text.trim().isEmpty &&
      (_heightFeet.text.trim().isNotEmpty ||
          _heightInches.text.trim().isNotEmpty);
  bool get _hasEdits =>
      _workspace != null &&
      (_hasIncompleteHeight || !mapEquals(_workspace!.answers, _answers));
  @override
  void initState() {
    super.initState();
    _checkpoints = ref.read(intakeDraftCheckpointStoreProvider);
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(_syncDraft()),
      onResume: () {
        if (!_saving && !_checking && _draftRequest == null) unawaited(_load());
      },
    );
    unawaited(_load());
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _lifecycle.dispose();
    _heightFeet.dispose();
    _heightInches.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_checking) return;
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
      final checkpoint = _workspace == null
          ? await _checkpoints.read(widget.clientId)
          : null;
      if (!mounted) return;
      setState(() {
        final previous = _workspace;
        if (previous != null &&
            _hasEdits &&
            !mapEquals(fresh.answers, _answers)) {
          if (previous.version != fresh.version ||
              previous.draftRevision != fresh.draftRevision) {
            _newerWorkspace = fresh;
          } else {
            _workspace = fresh;
            _newerWorkspace = null;
          }
        } else {
          final imperialHeight = _imperialHeight;
          _applyWorkspace(fresh);
          if (defaults.isNotEmpty) {
            _writeAnswers({...defaults, ...fresh.answers});
          }
          if (checkpoint != null && fresh.version == checkpoint.version) {
            _restoreCheckpoint(fresh, checkpoint);
          } else if (previous == null && fresh.draftRevision > 0) {
            _step = IntakeStep.values.firstWhere(
              (step) => _stepHasErrors(step, complete: true),
              orElse: () => IntakeStep.food,
            );
          }
          _restoreImperialHeight(imperialHeight);
          if (previous == null &&
              (widget.bmiCheckIn || widget.returnToProgress)) {
            _step = IntakeStep.measurements;
          }
        }
        _checking = false;
      });
      if (checkpoint != null) _scheduleDraftSync();
      unawaited(_resolvePackageName());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (_accessDenied(error)) _forgetIntake();
        _checking = false;
        _loadError = _errorMessage(error);
      });
    }
  }

  Future<void> _resolvePackageName() async {
    final controller = ref.read(
      clientDetailsControllerProvider(widget.clientId),
    );
    try {
      final package = await controller.currentPackage();
      if (!mounted ||
          package == null ||
          _workspace == null ||
          _saving ||
          _newerWorkspace != null) {
        return;
      }
      final field = _controllers[IntakeField.packageChoice]!;
      final current = field.text.trim();
      setState(() {
        _packageName = package.name;
        if (current.isEmpty || current == package.id) {
          field.text = package.name;
          _requestId = null;
        }
      });
      if (_hasEdits) _rememberDraft();
    } on Object {
      // Package lookup is optional; the saved answer remains editable.
    }
  }

  Future<Map<IntakeField, String>> _startingMeasurements() async {
    try {
      final progress = await ref.read(
        clientOnboardingProgressProvider(widget.clientId).future,
      );
      if (progress.status == ClientOnboardingStatus.completed) {
        return {
          if (progress.heightCm case final height?)
            IntakeField.height: height.toString(),
          if (progress.weightKg case final weight?)
            IntakeField.weight: weight.toString(),
        };
      }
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

  void _restoreImperialHeight(IntakeHeightDraft? draft) {
    if (draft == null) return;
    _useFeetAndInches = true;
    if (draft.centimeters == _height.text.trim()) {
      _heightFeet.text = draft.feet;
      _heightInches.text = draft.inches;
    } else {
      _showHeightInFeetAndInches();
    }
  }

  void _chooseHeightUnits(bool useFeetAndInches) {
    if (_useFeetAndInches == useFeetAndInches) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _useFeetAndInches = useFeetAndInches;
      if (useFeetAndInches) _showHeightInFeetAndInches();
      _writeError = null;
    });
    _rememberDraft();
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

  void _restoreCheckpoint(
    IntakeFormWorkspace fresh,
    IntakeDraftCheckpoint checkpoint,
  ) {
    _step = checkpoint.step;
    final overlaps = checkpoint.edited.entries.any((entry) {
      final remote = fresh.answers[entry.key] ?? '';
      return remote != (checkpoint.original[entry.key] ?? '') &&
          remote != checkpoint.syncing[entry.key] &&
          remote != entry.value.trim();
    });
    if (overlaps) {
      _newerWorkspace = fresh;
      _workspace = IntakeFormWorkspace(
        answers: {
          for (final entry in fresh.answers.entries)
            if (!checkpoint.edited.containsKey(entry.key))
              entry.key: entry.value,
          ...checkpoint.original,
        },
        version: fresh.version,
        draftRevision: fresh.draftRevision,
        profileReady: fresh.profileReady,
        paymentVerified: fresh.paymentVerified,
        clientAge: fresh.clientAge,
        latest: fresh.latest,
      );
    }
    _writeAnswers({..._workspace!.answers, ...checkpoint.edited});
    _restoreImperialHeight(checkpoint.imperialHeight);
  }

  void _rememberDraft() {
    final base = _workspace;
    if (base == null) return;
    final edited = <IntakeField, String>{
      for (final entry in _controllers.entries)
        if ((entry.key == IntakeField.height && _hasIncompleteHeight) ||
            entry.value.text != (base.answers[entry.key] ?? '') ||
            _syncingAnswers != null &&
                entry.value.text.trim() != (_syncingAnswers![entry.key] ?? ''))
          entry.key: entry.value.text,
    };
    final write = ++_checkpointWrite;
    unawaited(
      _checkpoints
          .save(widget.clientId, (
            version: base.version,
            step: _step,
            original: {
              for (final field in edited.keys) field: ?base.answers[field],
            },
            syncing: {
              if (_syncingAnswers != null)
                for (final field in edited.keys)
                  field: _syncingAnswers![field] ?? '',
            },
            edited: edited,
            imperialHeight: _imperialHeight,
          ))
          .then((saved) {
            if (!mounted || write != _checkpointWrite) return;
            final failed = !saved;
            if (_checkpointFailed != failed) {
              setState(() => _checkpointFailed = failed);
            }
          }),
    );
  }

  void _scheduleDraftSync() {
    _draftTimer?.cancel();
    _draftTimer = Timer(
      const Duration(milliseconds: 650),
      () => unawaited(_syncDraft()),
    );
  }

  Future<void> _syncDraft() {
    _draftTimer?.cancel();
    if (_draftRequest case final pending?) return pending;
    final base = _workspace;
    if (!_hasEdits ||
        _checking ||
        _saving ||
        _newerWorkspace != null ||
        base?.profileReady != true ||
        IntakeStep.values.any(
          (step) => _stepHasErrors(step, complete: false),
        )) {
      return Future.value();
    }
    final snapshot = _answers;
    _syncingAnswers = snapshot;
    _rememberDraft();
    return _draftRequest = _writeServerDraft(base!, snapshot).whenComplete(() {
      _draftRequest = null;
      _syncingAnswers = null;
      if (mounted) _rememberDraft();
    });
  }

  Future<void> _writeServerDraft(
    IntakeFormWorkspace base,
    Map<IntakeField, String> snapshot,
  ) async {
    try {
      final saved = await _repository.saveDraft(widget.clientId, (
        answers: snapshot,
        version: base.version,
        draftRevision: base.draftRevision,
      ));
      if (!mounted) return;
      setState(() => _workspace = saved);
      if (!mapEquals(snapshot, _answers)) _scheduleDraftSync();
      ref.invalidate(clientOnboardingJourneyProvider(widget.clientId));
    } catch (error) {
      if (!mounted) return;
      if (_accessDenied(error) ||
          error is ClientIntakeException &&
              error.failure == ClientIntakeFailure.conflict) {
        await _load();
      }
    }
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
    final imperialHeight = _imperialHeight;
    final hasIncompleteHeight = _hasIncompleteHeight;
    setState(() {
      _applyWorkspace(latest);
      if (keepEdits) {
        _writeAnswers({
          for (final field in IntakeField.values)
            if (edited[field] != original[field] ||
                (field == IntakeField.height && hasIncompleteHeight))
              field: edited[field] ?? ''
            else if (latest.answers.containsKey(field))
              field: latest.answers[field]!,
        });
        _restoreImperialHeight(imperialHeight);
      }
    });
    _rememberDraft();
    if (keepEdits) _scheduleDraftSync();
  }

  void _answerChanged(IntakeField field) {
    setState(() {
      _requestId = null;
      _writeError = null;
    });
    _rememberDraft();
    _scheduleDraftSync();
  }

  String? _fieldError(IntakeField field, {required bool complete}) {
    final value = _controllers[field]!.text.trim();
    if (field == IntakeField.height && _useFeetAndInches) {
      return validateHeightInFeetAndInches(
        value,
        _heightFeet.text.trim(),
        _heightInches.text.trim(),
        complete: complete,
      );
    }
    return validateIntakeField(field, value, complete: complete);
  }

  bool _stepHasErrors(IntakeStep step, {required bool complete}) => step.fields
      .any((field) => _fieldError(field, complete: complete) != null);

  void _showErrors(IntakeStep step, {required bool complete}) {
    setState(() {
      _step = step;
      _showValidation = complete;
      _writeError = 'Check the highlighted fields.';
    });
    _rememberDraft();
  }

  void _goToStep(IntakeStep step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _showValidation = null;
      _writeError = null;
    });
    _rememberDraft();
  }

  Future<void> _next() async {
    if (_stepHasErrors(_step, complete: true)) {
      _showErrors(_step, complete: true);
      return;
    }
    final base = _workspace;
    if (base?.profileReady == false) {
      setState(() => _saving = true);
      try {
        if (await _prepareProfileForSave(base!) == null || !mounted) return;
      } catch (error) {
        if (mounted) setState(() => _writeError = _errorMessage(error));
        return;
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }
    _goToStep(IntakeStep.values[_step.index + 1]);
    await _syncDraft();
  }

  Future<bool> _submit() async {
    _draftTimer?.cancel();
    await _draftRequest;
    if (!mounted) return false;
    final base = _workspace;
    if (base == null || _checking || _saving || _newerWorkspace != null) {
      return false;
    }
    for (final step in IntakeStep.values) {
      if (_stepHasErrors(step, complete: true)) {
        _showErrors(step, complete: true);
        return false;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _writeError = null;
    });
    try {
      final ready = await _prepareProfileForSave(base);
      if (!mounted || ready == null) return false;
      final change = (
        answers: _answers,
        version: ready.version,
        draftRevision: ready.draftRevision,
      );
      final saved = await _repository.submit(
        widget.clientId,
        change,
        _requestId ??= _newRequestId(),
      );
      await _checkpoints.save(widget.clientId, null);
      if (!mounted) return false;
      setState(() => _applyWorkspace(saved));
      ref.invalidate(clientOnboardingJourneyProvider(widget.clientId));
      ref.invalidate(ownClientIntakeProvider(widget.clientId));
      ref.invalidate(clientMeasurementHistoryProvider(widget.clientId));
      ref.invalidate(clientBmiCheckInProvider(widget.clientId));
      final router = GoRouter.maybeOf(context);
      _announce(
        'Health intake submitted.',
        action: router != null
            ? SnackBarAction(
                label: 'Review sharing',
                onPressed: () =>
                    router.push(AppRoutes.clientPrivacyPreferences),
              )
            : null,
      );
      if (router != null) {
        if ((widget.bmiCheckIn || widget.returnToProgress) && router.canPop()) {
          router.pop();
        } else {
          router.go(
            widget.returnToProgress
                ? AppRoutes.clientWellness
                : AppRoutes.clientHome,
          );
        }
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
        setState(() => _writeError = _errorMessage(error, saving: true));
        if (error is ClientIntakeException &&
            error.failure == ClientIntakeFailure.conflict) {
          await _load();
        }
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<IntakeFormWorkspace?> _prepareProfileForSave(
    IntakeFormWorkspace workspace,
  ) async {
    if (workspace.profileReady == true) return workspace;
    if (workspace.profileReady == null) {
      throw const ClientIntakeException(
        ClientIntakeFailure.server,
        'FitNep’s server needs an update before it can save this form.',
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
        'FitNep could not confirm your date of birth. Please try again.',
      );
    }
    setState(() => _workspace = fresh);
    return fresh;
  }

  void _announce(String message, {SnackBarAction? action}) =>
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            action: action,
            duration: const Duration(seconds: 5),
            persist: false,
          ),
        );

  bool _accessDenied(Object error) =>
      error is ClientIntakeException &&
      (error.failure == ClientIntakeFailure.forbidden ||
          error.failure == ClientIntakeFailure.unauthorized);

  String _errorMessage(Object error, {bool saving = false}) => switch (error) {
    ClientIntakeException(:final message) => message,
    AuthorizationFailure(:final message) => message,
    _ =>
      saving
          ? 'Could not confirm your intake was saved. Please try again.'
          : 'Could not open your intake. Please try again.',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: Text(widget.bmiCheckIn ? 'BMI check-in' : 'Health intake'),
      actions: [
        if (_workspace?.latest != null &&
            !_checking &&
            !_saving &&
            _loadError == null)
          IconButton(
            tooltip: 'Intake history',
            onPressed: () async {
              await context.pushNamed(AppRoutes.ownIntakeHistoryName);
              if (mounted) await _load();
            },
            icon: const Icon(Icons.history),
          ),
        const TopBackButton(),
      ],
    ),
    body: SafeArea(top: false, child: _buildBody(context)),
  );

  Widget _buildBody(BuildContext context) {
    if (_workspace == null && _checking) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_workspace == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _loadError ?? 'Could not open your intake.',
                textAlign: TextAlign.center,
              ),
              TextButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    final workspace = _workspace!;
    final latest = workspace.latest;
    final pending = latest?.status == ClientIntakeStatus.informationRequested;
    final enabled = !_saving && _newerWorkspace == null;
    final canSave = enabled && !_checking;
    final checkInDue =
        widget.bmiCheckIn &&
        (ref
                .watch(clientBmiCheckInProvider(widget.clientId))
                .asData
                ?.value
                ?.isDueAt(DateTime.now()) ??
            false);
    final canSubmit =
        canSave &&
        workspace.paymentVerified &&
        (latest == null ||
            workspace.draftRevision > 0 ||
            _hasEdits ||
            checkInDue);
    final lastStep = _step == IntakeStep.food;
    return Form(
      autovalidateMode: _showValidation == null
          ? AutovalidateMode.disabled
          : AutovalidateMode.always,
      child: SingleChildScrollView(
        key: ValueKey(_step),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GradientHeader(
              key: const Key('intake_step_header'),
              borderRadius: BorderRadius.circular(24),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Step ${_step.index + 1} of ${IntakeStep.values.length}',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _step.label,
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: (_step.index + 1) / IntakeStep.values.length,
                      semanticsLabel: 'Health intake progress',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (widget.bmiCheckIn && _step == IntakeStep.measurements)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Confirm or update your height and weight, then submit '
                  'your intake to record this check-in.',
                ),
              ),
            if (_loadError case final message?)
              Card(
                child: ListTile(
                  title: Text(message),
                  subtitle: TextButton(
                    onPressed: _checking || _saving ? null : _load,
                    child: const Text('Reload saved intake'),
                  ),
                ),
              ),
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
            const SizedBox(height: 12),
            if (_step.fields.any((field) => field.required))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '* Required fields',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            IntakeFormFields(
              step: _step,
              controllers: _controllers,
              enabled: enabled && !_checking,
              age: workspace.clientAge,
              packageName: _packageName,
              onChanged: _answerChanged,
              validator: (field) =>
                  _fieldError(field, complete: _showValidation == true),
              heightInput: IntakeHeightInput(
                centimeters: _height,
                feet: _heightFeet,
                inches: _heightInches,
                useFeetAndInches: _useFeetAndInches,
                enabled: enabled && !_checking,
                onUnitsChanged: _chooseHeightUnits,
                onCentimetersChanged: () => _answerChanged(IntakeField.height),
                onFeetAndInchesChanged: _changeHeightParts,
                validator: () => _fieldError(
                  IntakeField.height,
                  complete: _showValidation == true,
                ),
              ),
            ),
            if (_writeError case final error?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            if ((_saving || _checking) &&
                (ModalRoute.isCurrentOf(context) ?? true))
              const LinearProgressIndicator(),
            if (lastStep && !workspace.paymentVerified)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'You can submit once your package payment is verified.',
                ),
              ),
            if (lastStep)
              FilledButton(
                onPressed: canSubmit ? _submit : null,
                child: Text(
                  widget.bmiCheckIn
                      ? 'Save check-in'
                      : latest == null
                      ? 'Submit intake'
                      : 'Submit updated intake',
                ),
              )
            else
              FilledButton(
                onPressed: canSave ? _next : null,
                child: const Text('Next'),
              ),
            if (_step != IntakeStep.measurements)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: canSave
                      ? () => _goToStep(IntakeStep.values[_step.index - 1])
                      : null,
                  child: const Text('Back'),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              _checkpointFailed
                  ? 'Draft could not be saved on this device.'
                  : 'Draft saves automatically on this device.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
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
