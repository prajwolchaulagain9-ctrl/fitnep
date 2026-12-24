import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class SupportChatVoicePlayback {
  final _player = AudioPlayer();
  Directory? _temporaryDirectory;
  Future<void>? _starting;
  bool _disposed = false;

  Stream<PlayerState> get states => _player.onPlayerStateChanged;
  Stream<Duration> get positions => _player.onPositionChanged;
  Stream<Duration> get durations => _player.onDurationChanged;

  Future<void> play(Uint8List bytes) async {
    final playing = _starting = _play(bytes);
    try {
      await playing;
    } finally {
      _starting = null;
    }
  }

  Future<void> _play(Uint8List bytes) async {
    const mime = 'audio/wav';
    if (_player.source != null) {
      await _player.resume();
    } else if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      // These platforms require a file. Own its lifetime instead of letting
      // the player leave its default cache file on disk.
      final parent = await getTemporaryDirectory();
      final folder = _temporaryDirectory ??= await parent.createTemp(
        'fitnep-voice-',
      );
      final file = File('${folder.path}/message.wav');
      await file.writeAsBytes(bytes);
      if (!_disposed) {
        await _player.play(DeviceFileSource(file.path, mimeType: mime));
      }
    } else {
      await _player.play(BytesSource(bytes, mimeType: mime));
    }
  }

  Future<void> pause() async {
    await _starting;
    if (!_disposed) await _player.pause();
  }

  Future<void> dispose() async {
    _disposed = true;
    try {
      try {
        await _starting;
      } catch (_) {
        // A failed start has already been shown by the player view.
      }
      await _player.dispose();
    } finally {
      await _temporaryDirectory?.delete(recursive: true);
    }
  }
}
