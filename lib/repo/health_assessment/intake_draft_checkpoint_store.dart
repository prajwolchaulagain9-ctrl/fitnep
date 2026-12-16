import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../model/health_assessment/client_intake_form.dart';
import '../../model/shared/app_config.dart';

typedef IntakeDraftCheckpoint = ({
  int version,
  IntakeStep step,
  Map<IntakeField, String> original,
  Map<IntakeField, String> syncing,
  Map<IntakeField, String> edited,
  IntakeHeightDraft? imperialHeight,
});

typedef IntakeHeightDraft = ({String centimeters, String feet, String inches});

final intakeDraftCheckpointStoreProvider = Provider<IntakeDraftCheckpointStore>(
  (ref) => IntakeDraftCheckpointStore(),
);

class IntakeDraftCheckpointStore {
  IntakeDraftCheckpointStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;
  Future<void> _pending = Future.value();

  String _key(String uid) =>
      'fitnep_intake_checkpoint_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  Future<IntakeDraftCheckpoint?> read(String uid) async {
    await _pending;
    try {
      final stored = await _storage.read(key: _key(uid));
      if (stored == null) return null;
      final data = jsonDecode(stored);
      if (data case {
        'version': final int version,
        'step': final String step,
        'original': final Map original,
        'edited': final Map edited,
      }) {
        return (
          version: version,
          step: IntakeStep.values.byName(step),
          original: _decodeAnswers(original),
          syncing: _decodeAnswers(data['syncing'] as Map? ?? {}),
          edited: _decodeAnswers(edited),
          imperialHeight: switch (data['imperial_height']) {
            {
              'centimeters': final String centimeters,
              'feet': final String feet,
              'inches': final String inches,
            } =>
              (centimeters: centimeters, feet: feet, inches: inches),
            _ => null,
          },
        );
      }
    } on Object {
      // An unavailable store or an invalid checkpoint can fall back to the server.
    }
    return null;
  }

  Future<bool> save(String uid, IntakeDraftCheckpoint? checkpoint) async {
    var saved = false;
    _pending = _pending.then((_) async {
      try {
        final key = _key(uid);
        if (checkpoint == null) {
          await _storage.delete(key: key);
        } else {
          await _storage.write(
            key: key,
            value: jsonEncode({
              'version': checkpoint.version,
              'step': checkpoint.step.name,
              'original': _encodeAnswers(checkpoint.original),
              'syncing': _encodeAnswers(checkpoint.syncing),
              'edited': _encodeAnswers(checkpoint.edited),
              if (checkpoint.imperialHeight case final height?)
                'imperial_height': {
                  'centimeters': height.centimeters,
                  'feet': height.feet,
                  'inches': height.inches,
                },
            }),
          );
        }
        saved = true;
      } on Object {
        // Report storage failure without blocking access to the online form.
      }
    });
    await _pending;
    return saved;
  }

  Map<String, String> _encodeAnswers(Map<IntakeField, String> answers) =>
      answers.map((field, value) => MapEntry(field.key, value));

  Map<IntakeField, String> _decodeAnswers(Map answers) => {
    for (final field in IntakeField.values)
      if (answers[field.key] case final String value) field: value,
  };
}
