import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../repo/support_chat/support_chat_voice_playback.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class SupportChatVoicePlayer extends StatefulWidget {
  const SupportChatVoicePlayer({required this.bytes, super.key});

  final Uint8List bytes;

  @override
  State<SupportChatVoicePlayer> createState() => _SupportChatVoicePlayerState();
}

class _SupportChatVoicePlayerState extends State<SupportChatVoicePlayer> {
  SupportChatVoicePlayback? _audio;
  late final AppLifecycleListener _lifecycle;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _loading = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    if (widget.bytes.length > 44) {
      final rate = ByteData.sublistView(widget.bytes)
          .getUint32(24, Endian.little);
      if (rate > 0) {
        _duration = Duration(
          milliseconds: (widget.bytes.length - 44) * 500 ~/ rate,
        );
      }
    }
    _lifecycle = AppLifecycleListener(onHide: () => unawaited(_pause()));
  }

  SupportChatVoicePlayback _createPlayback() {
    final player = SupportChatVoicePlayback();
    _subscriptions.addAll([
      player.states.listen((state) {
        if (!mounted) return;
        setState(() {
          _playing = state == PlayerState.playing;
          if (state == PlayerState.completed) _position = Duration.zero;
        });
      }),
      player.positions.listen((value) {
        if (mounted) setState(() => _position = value);
      }),
      player.durations.listen((value) {
        if (mounted && value > Duration.zero) setState(() => _duration = value);
      }),
    ]);
    return player;
  }

  Future<void> _toggle() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final player = _audio ??= _createPlayback();
      if (_playing) {
        await player.pause();
      } else {
        await player.play(widget.bytes);
      }
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pause() async {
    try {
      await _audio?.pause();
    } catch (_) {
      // Playback already failed or the audio session is gone.
    }
  }

  Future<void> _close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    try {
      await _audio?.dispose();
    } catch (_) {
      // The view is closing and the platform player may already be gone.
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_close());
    super.dispose();
  }

  String _time(Duration duration) =>
      '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';

  /// Sage green in dark mode, where purple marks a category. Null for a disabled
  /// button keeps the standard disabled colours, as while loading.
  ButtonStyle? _buttonStyle(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.light) return null;
    final sage = fitToneColors(context, FitTone.brand);
    WidgetStateProperty<Color?> enabled(Color color) =>
        WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled) ? null : color,
        );
    return ButtonStyle(
      backgroundColor: enabled(sage.background),
      foregroundColor: enabled(sage.foreground),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = _duration.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0);
    return Center(
      child: FitCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: [
            Row(
              spacing: AppSpacing.md,
              children: [
                IconButton.filledTonal(
                  style: _buttonStyle(context),
                  onPressed: _loading ? null : _toggle,
                  tooltip: _playing ? 'Pause recording' : 'Play recording',
                  icon: Icon(
                    _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
                Expanded(
                  child: LinearProgressIndicator(
                    value: progress,
                    semanticsLabel: 'Playback progress',
                  ),
                ),
                Text(
                  _time(
                    _playing || _position > Duration.zero
                        ? _position
                        : _duration,
                  ),
                ),
              ],
            ),
            if (_error)
              const FitErrorText(
                'Could not play the recording. Tap play to retry.',
              ),
          ],
        ),
      ),
    );
  }
}
