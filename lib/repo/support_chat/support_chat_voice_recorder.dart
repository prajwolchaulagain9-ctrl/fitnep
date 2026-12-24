import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import '../../model/support_chat/support_chat_attachment_draft.dart';
import '../packages/package_repository.dart' show newPackageRequestId;

final supportChatVoiceRecorderProvider =
    Provider<SupportChatVoiceRecorder Function()>(
      (ref) => SupportChatVoiceRecorder.new,
    );

const supportChatVoiceLimit = Duration(seconds: 45);

bool get supportsChatRecording =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Records directly to memory so cancelling does not leave behind a file.
class SupportChatVoiceRecorder {
  final _recorder = AudioRecorder();
  final _pcm = BytesBuilder(copy: false);
  var _config = _request;
  Object? _captureError;
  static const _request = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: 16000,
    numChannels: 1,
  );

  Future<void> start() async {
    if (!await _recorder.hasPermission()) {
      throw const FormatException(
        'Allow microphone access in your device settings to record a message.',
      );
    }
    _config = _request;
    _captureError = null;
    _pcm.clear();
    await _recorder.setOnConfigChanged((config) => _config = config);
    final stream = await _recorder.startStream(_request);
    stream.listen((samples) {
      const maxSampleBytes = 48000 * 2 * 45;
      if (_pcm.length + samples.length <= maxSampleBytes) _pcm.add(samples);
    }, onError: (Object error) => _captureError = error);
  }

  Future<SupportChatAttachmentDraft> finish() async {
    await _recorder.stop();
    if (_captureError case final error?) throw error;
    final samples = _pcm.takeBytes();
    final rate = _config.sampleRate;
    if (_config.numChannels != 1 || rate < 8000 || rate > 48000) {
      throw const FormatException('This microphone format is unsupported.');
    }
    final maxBytes = rate * 2 * supportChatVoiceLimit.inSeconds;
    final length = samples.length.clamp(0, maxBytes) & ~1;
    if (length < rate ~/ 5) {
      throw const FormatException('Record a little longer and try again.');
    }
    final header = ByteData(44)
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, 36 + length, Endian.little)
      ..setUint32(8, 0x57415645) // WAVE
      ..setUint32(12, 0x666d7420) // fmt
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461) // data
      ..setUint32(40, length, Endian.little);
    final wav = Uint8List(44 + length)
      ..setRange(0, 44, header.buffer.asUint8List())
      ..setRange(44, 44 + length, samples);
    return SupportChatAttachmentDraft(
      fileName: 'Voice message.wav',
      contentType: 'audio/wav',
      bytes: wav,
      requestId: newPackageRequestId(),
    );
  }

  Future<void> dispose() async {
    try {
      await _recorder.dispose();
    } finally {
      _pcm.clear();
    }
  }
}
