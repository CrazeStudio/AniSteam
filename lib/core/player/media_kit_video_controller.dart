import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class MediaPlayerBufferRange {
  const MediaPlayerBufferRange(this.end);
  final Duration end;
}

class MediaPlayerValue {
  const MediaPlayerValue({
    this.isInitialized = false,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.size = const Size(1280, 720),
    this.buffered = const [],
  });

  final bool isInitialized;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final Size size;
  final List<MediaPlayerBufferRange> buffered;

  double get aspectRatio =>
      size.height > 0 ? size.width / size.height : 16 / 9;
}

/// Small compatibility layer keeping AniSteam's existing player controls while
/// moving playback to media_kit, which exposes real audio/subtitle track APIs.
class MediaKitVideoController {
  MediaKitVideoController.networkUrl(
    Uri uri, {
    Map<String, String> httpHeaders = const {},
  })  : _uri = uri,
        _headers = Map<String, String>.unmodifiable(httpHeaders),
        player = Player() {
    videoController = VideoController(player);
    _value = ValueNotifier(const MediaPlayerValue());
    _subscriptions = [
      player.stream.position.listen((_) => _refresh()),
      player.stream.duration.listen((_) => _refresh()),
      player.stream.playing.listen((_) => _refresh()),
      player.stream.buffer.listen((_) => _refresh()),
      player.stream.width.listen((_) => _refresh()),
      player.stream.height.listen((_) => _refresh()),
      player.stream.tracks.listen((_) => _refresh()),
      player.stream.track.listen((_) => _refresh()),
    ];
  }

  final Uri _uri;
  final Map<String, String> _headers;
  final Player player;
  late final VideoController videoController;
  late final ValueNotifier<MediaPlayerValue> _value;
  late final List<StreamSubscription<dynamic>> _subscriptions;
  bool _initialized = false;
  bool _disposed = false;

  MediaPlayerValue get value => _value.value;
  ValueListenable<MediaPlayerValue> get valueListenable => _value;

  void addListener(VoidCallback listener) => _value.addListener(listener);
  void removeListener(VoidCallback listener) => _value.removeListener(listener);

  Future<void> initialize() async {
    await player.open(
      Media(_uri.toString(), httpHeaders: _headers),
      play: false,
    );
    _initialized = true;
    _refresh();
  }

  void _refresh() {
    if (_disposed) return;
    final state = player.state;
    final rawWidth = state.width ?? 0;
    final rawHeight = state.height ?? 0;
    final width = rawWidth > 0 ? rawWidth.toDouble() : 1280.0;
    final height = rawHeight > 0 ? rawHeight.toDouble() : 720.0;
    final buffer = state.buffer;
    _value.value = MediaPlayerValue(
      isInitialized: _initialized,
      isPlaying: state.playing,
      position: state.position,
      duration: state.duration,
      size: Size(width, height),
      buffered: buffer > Duration.zero
          ? [MediaPlayerBufferRange(buffer)]
          : const [],
    );
  }

  Future<void> play() => player.play();
  Future<void> pause() => player.pause();
  Future<void> seekTo(Duration position) => player.seek(position);
  Future<void> setPlaybackSpeed(double speed) => player.setRate(speed);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await player.dispose();
    _value.dispose();
  }
}
