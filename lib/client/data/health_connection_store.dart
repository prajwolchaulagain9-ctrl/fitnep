import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../shared/app_config.dart';

final healthConnectionStoreProvider = Provider<HealthConnectionStore>(
  (ref) => HealthConnectionStore(),
);

/// One account's Health Connect choice on this phone.
typedef HealthConnection = ({
  /// The client connected Health Connect and has not disconnected it since.
  bool connected,

  /// Names this installation to the server, so that its newer reading replaces
  /// its older one. Random, and never shared between accounts.
  String installationId,

  /// The Nepal date on which every readable day was last sent.
  String? sentAllOn,
});

/// Remembers the Health Connect choice per account, because permissions belong
/// to the phone: another client who signs in here has not connected anything.
/// No step count is stored on the phone.
class HealthConnectionStore {
  HealthConnectionStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;
  Future<void> _writes = Future.value();

  /// The totals sent since the app started, by account and Nepal date. Saves
  /// sending the same day again.
  final _sent = <String, Map<String, int>>{};

  String _key(String uid) =>
      'fitnep_health_connect_v1_${AppConfig.useFirebaseEmulators ? 'demo' : 'live'}_$uid';

  // Separate from the connection so a background save cannot undo a disconnect.
  String _syncKey(String uid) => 'last_sync_${_key(uid)}';

  Future<DateTime?> lastStepSync(String uid) async {
    final value = await _storage.read(key: _syncKey(uid));
    return DateTime.tryParse(value ?? '');
  }

  Future<void> recordStepSync(String uid, DateTime time) async {
    try {
      await _storage.write(
        key: _syncKey(uid),
        value: time.toUtc().toIso8601String(),
      );
    } on Exception {
      // The server already acknowledged the upload. Do not retry it for a label.
    }
  }

  /// Null when this account never connected on this phone.
  Future<HealthConnection?> read(String uid) async {
    await _writes;
    return _read(uid);
  }

  Future<HealthConnection?> _read(String uid) async {
    final value = await _storage.read(key: _key(uid));
    try {
      if (jsonDecode(value ?? 'null') case {
        'connected': final bool connected,
        'installation_id': final String installationId,
        'sent_all_on': final String? sentAllOn,
      }) {
        return (
          connected: connected,
          installationId: installationId,
          sentAllOn: sentAllOn,
        );
      }
    } on FormatException {
      // Damaged: the client connects again.
    }
    return null;
  }

  Future<void> _change(
    String uid,
    HealthConnection? Function(HealthConnection? current) change,
  ) {
    final write = _writes.then((_) async {
      final next = change(await _read(uid));
      if (next == null) return;
      await _storage.write(
        key: _key(uid),
        value: jsonEncode({
          'connected': next.connected,
          'installation_id': next.installationId,
          'sent_all_on': next.sentAllOn,
        }),
      );
    });
    _writes = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  /// Keeps the installation ID after disconnecting, so connecting again does
  /// not count as another installation.
  Future<void> setConnected(String uid, {required bool connected}) {
    _sent.remove(uid);
    return _change(
      uid,
      (current) => (
        connected: connected,
        installationId: current?.installationId ?? _newInstallationId(),
        sentAllOn: null,
      ),
    );
  }

  Map<String, int> sent(String uid) => Map.unmodifiable(_sent[uid] ?? const {});

  void addSent(String uid, Map<String, int> days) =>
      _sent.putIfAbsent(uid, () => {}).addAll(days);

  Future<void> setSentAllOn(String uid, String date) => _change(
    uid,
    (current) => current == null
        ? null
        : (
            connected: current.connected,
            installationId: current.installationId,
            sentAllOn: date,
          ),
  );

  /// After the client deleted their history. What was sent no longer counts.
  Future<void> forgetSent(String uid) async {
    _sent.remove(uid);
    await _storage.delete(key: _syncKey(uid));
    return _change(
      uid,
      (current) => current == null
          ? null
          : (
              connected: current.connected,
              installationId: current.installationId,
              sentAllOn: null,
            ),
    );
  }

  static String _newInstallationId() {
    final random = Random.secure();
    return 'install_${[for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  }
}
