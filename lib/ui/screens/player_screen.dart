import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:floating/floating.dart';
import '../../core/models/anime_models.dart';
import '../../core/player/media_kit_video_controller.dart';
import '../../core/api/playback_quality_resolver.dart';
import '../../core/api/provider_playback_resolver.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/player_controls.dart';
import '../widgets/player_side_sheet.dart';

enum _VideoFitMode { fit, fill, wide16x9 }

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.anime,
    required this.episodes,
    required this.initialIndex,
    required this.serverRepository,
    required this.library, this.initialServers, this.onFallbackToEmbed,
  });

  final AnimeItem anime;
  final List<EpisodeItem> episodes;
  final int initialIndex;
  final ServerRepository serverRepository;
  final LibraryStore library; final List<ServerEntry>? initialServers; final VoidCallback? onFallbackToEmbed;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late int _episodeIndex;
  MediaKitVideoController? _controller;
  Timer? _hideTimer;
  Timer? _progressTimer;
  Timer? _rippleTimer;
  StreamSubscription<String>? _playerErrorSubscription;
  bool _handlingPlaybackError = false;
  String? _preferredAudioLanguage;
  String? _preferredSubtitleLanguage;
  bool _subtitlesDisabled = false;
  final Floating _floatingPip = Floating();
  double _brightnessLevel = 0.75;
  double _volumeLevel = 1.0;
  int _skipSeconds = 10;
  int _gestureSide = 0;
  double _gestureAccumDx = 0;
  Duration? _scrubStartPosition;
  Duration? _scrubPreviewPosition;
  String? _levelHudLabel;
  Timer? _levelHudTimer;
  Timer? _upNextTimer;
  int _upNextCountdown = 0;
  bool _upNextDismissed = false;
  bool _showUpNextBanner = false;

  bool _loading = true;
  bool _showControls = true;
  bool _showSideSheet = false;
  int _sideSheetTab = 0;
  bool _isFullscreen = false;
  bool _isLocked = false;
  bool _autoAdvancing = false; bool _didAutoFallback = false;
  double _playbackSpeed = 1.0;
  _VideoFitMode _fitMode = _VideoFitMode.fit;
  String _statusText = 'Loading servers...';
  String? _error;

  String? _seekRippleLabel;
  bool _seekRippleLeft = false;

  List<ServerEntry> _servers = const [];
  final Set<String> _triedServerIds = {};
  ServerEntry? _selectedServer;
  List<PlaybackSource> _sources = const [];
  PlaybackSource? _selectedSource;
  InAppWebViewController? _embedController;
  String? _embedUrl;
  bool _showEmbedFallback = false;
  bool _embedLoading = false;
  String? _embedError;
  bool _captureClaimed = false;
  String? _pendingEmbedFallbackUrl;

  String get _fitLabel => switch (_fitMode) {
        _VideoFitMode.fit => 'Fit',
        _VideoFitMode.fill => 'Fill',
        _VideoFitMode.wide16x9 => '16:9',
      };

  @override
  void initState() {
    super.initState();
    _episodeIndex = widget.initialIndex.clamp(0, widget.episodes.length - 1);
    _skipSeconds = widget.library.defaultSkipSeconds;
    unawaited(_loadApplicationBrightness());
    if (widget.library.keepScreenAwake) WakelockPlus.enable();
    _loadEpisode();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _rippleTimer?.cancel();
    _levelHudTimer?.cancel();
    _upNextTimer?.cancel();
    _playerErrorSubscription?.cancel();
    _saveProgressSnapshot();
    _controller?.removeListener(_handleControllerTick);
    _controller?.dispose();
    WakelockPlus.disable();
    _exitFullscreenSystemUi();
    super.dispose();
  }

  void _handleControllerTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (_showSideSheet && mounted) setState(() {});
    final hasNext = _episodeIndex < widget.episodes.length - 1;
    if (!hasNext) return;
    final duration = controller.value.duration;
    final position = controller.value.position;
    if (duration > Duration.zero && duration - position <= const Duration(seconds: 20) &&
        !_showUpNextBanner && !_upNextDismissed) {
      setState(() => _showUpNextBanner = true);
    }
    if (_autoAdvancing || !widget.library.autoplayNext) return;
    if (duration > const Duration(seconds: 5) &&
        position >= duration - const Duration(milliseconds: 500)) {
      _startUpNextCountdown();
    }
  }

  void _startUpNextCountdown() {
    if (_upNextTimer != null || _autoAdvancing || !widget.library.autoplayNext) return;
    setState(() => _upNextCountdown = 5);
    _upNextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !widget.library.autoplayNext || _upNextDismissed) {
        timer.cancel();
        _upNextTimer = null;
        if (mounted) setState(() => _upNextCountdown = 0);
        return;
      }
      if (_upNextCountdown <= 1) {
        timer.cancel();
        _upNextTimer = null;
        _advanceToNextEpisode();
      } else {
        setState(() => _upNextCountdown--);
      }
    });
  }

  void _advanceToNextEpisode() {
    if (_autoAdvancing || _episodeIndex >= widget.episodes.length - 1) return;
    _autoAdvancing = true;
    _upNextTimer?.cancel();
    _upNextTimer = null;
    _saveProgressSnapshot();
    setState(() {
      _upNextCountdown = 0;
      _episodeIndex++;
      _showControls = true;
    });
    _loadEpisode();
  }

  void _dismissUpNext() {
    _upNextTimer?.cancel();
    _upNextTimer = null;
    setState(() {
      _upNextDismissed = true;
      _showUpNextBanner = false;
      _upNextCountdown = 0;
    });
  }

  Future<void> _loadEpisode() async {
    final ep = widget.episodes[_episodeIndex];
    _triedServerIds.clear();
    _autoAdvancing = false;
    _upNextTimer?.cancel();
    _upNextCountdown = 0;
    _upNextDismissed = false;
    _showUpNextBanner = false;
    setState(() {
      _loading = true;
      _statusText = 'Loading servers...';
      _error = null;
      _servers = const [];
      _sources = const [];
      _selectedServer = null;
      _selectedSource = null;
      _embedUrl = null;
      _showEmbedFallback = false;
      _embedLoading = false;
      _embedError = null;
      _embedController = null;
      _captureClaimed = false;
      _pendingEmbedFallbackUrl = null;
    });
    try {
     final List<ServerEntry> servers; if (widget.initialServers != null && widget.initialServers!.isNotEmpty) { servers = widget.initialServers!; } else { servers = await widget.serverRepository.getServers(
        anime: widget.anime,
        episode: ep,
      ); }
      if (!mounted) return;
      
      if (servers.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'No playable servers found for this episode.';
        }); _triggerAutoFallback();
        return;
      }
      setState(() => _statusText = 'Checking ${servers.length} servers...'); final probed = await widget.serverRepository.probeAndFilterServers(servers); if (!mounted) return; setState(() => _servers = probed.working); if (probed.working.isEmpty) { setState(() { _loading = false; _error = probed.errors.isEmpty ? 'No working servers found for this episode.' : probed.errors.entries.map((e) => '${e.key}: ${e.value}').take(4).join('\n'); }); _triggerAutoFallback(); return; } final preferred = widget.library.preferredLanguage.toLowerCase();
      final match = probed.working.firstWhere(
        (s) => s.type.toLowerCase() == preferred,
        orElse: () => probed.working.first,
      );
      final resolvedSources = probed.resolved[match.id]; if (resolvedSources != null && resolvedSources.isNotEmpty) { _triedServerIds.add(match.id); setState(() { _selectedServer = match; _sources = resolvedSources; }); await _playSource(resolvedSources.first, isQualitySwitch: false); } else { await _selectServer(match); }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      }); _triggerAutoFallback();
    }
  }

  void _triggerAutoFallback() {
    if (widget.onFallbackToEmbed != null && !_didAutoFallback) {
      _didAutoFallback = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFallbackToEmbed!();
      });
    }
  }

  Future<void> _selectServer(ServerEntry server) async {
    _triedServerIds.add(server.id);
    setState(() {
      _selectedServer = server;
      _showEmbedFallback = false;
      _embedUrl = null;
      _embedController = null;
      _embedLoading = false;
      _embedError = null;
      _captureClaimed = false;
      _loading = true;
      _statusText = 'Resolving ${server.name}...';
      _error = null;
    });
    try {
      final allSources =
          await widget.serverRepository.resolveServerQualities(server: server);
      if (!mounted) return;
      final playable = allSources.where((s) => !s.isEmbed).toList();
      if (playable.isEmpty) {
        final embedSources = allSources.where((source) => source.isEmbed).toList(growable: false);
        if (embedSources.isNotEmpty && embedSources.first.url.isNotEmpty) {
          // Keep the embed as a last-resort fallback. Check all servers for a
          // native stream before opening the first iframe-only provider.
          _pendingEmbedFallbackUrl ??= embedSources.first.url;
        }
        final provider = allSources.isNotEmpty ? allSources.first.provider : server.name;
        if (!_tryFallbackServer('No native stream from $provider; checking another server.')) {
          final fallback = _pendingEmbedFallbackUrl;
          if (fallback != null && fallback.isNotEmpty) {
            _openEmbedFallback(fallback);
          } else {
            setState(() {
              _loading = false;
              _error = 'No native stream was returned by any available server.';
            }); _triggerAutoFallback();
          }
        }
        return;
      }
      setState(() => _sources = playable);
      await _playSource(playable.first, isQualitySwitch: false);
    } catch (e) {
      if (!mounted) return;
      if (!_tryFallbackServer(e.toString())) {
        final fallback = _pendingEmbedFallbackUrl;
        if (fallback != null && fallback.isNotEmpty) {
          _openEmbedFallback(fallback);
        } else {
          setState(() {
            _loading = false;
            _error = e.toString();
          }); _triggerAutoFallback();
        }
      }
    }
  }

  bool _tryFallbackServer(String reason) {
    for (final s in _servers) {
      if (!_triedServerIds.contains(s.id)) {
        _selectServer(s);
        return true;
      }
    }
    return false;
  }

  Future<void> _playSource(
    PlaybackSource source, {
    bool isQualitySwitch = true,
  }) async {
    final oldController = _controller;
    final previousPosition = oldController?.value.position;
    final wasPlaying = oldController?.value.isPlaying ?? true;

    oldController?.removeListener(_handleControllerTick);
    await _playerErrorSubscription?.cancel();
    _playerErrorSubscription = null;
    _progressTimer?.cancel();
    await oldController?.dispose();

    final controller = MediaKitVideoController.networkUrl(
      Uri.parse(source.url),
      httpHeaders: source.headers,
    );
    _handlingPlaybackError = false;
    _playerErrorSubscription = controller.player.stream.error.listen((message) {
      if (!mounted || _controller != controller || _handlingPlaybackError) return;
      _handlingPlaybackError = true;
      unawaited(_handleRuntimePlaybackError(controller, message));
    });
    setState(() {
      _selectedSource = source;
      _controller = controller;
      _loading = true;
      _statusText = isQualitySwitch
          ? 'Switching to ${source.quality}...'
          : 'Preparing first frame...';
      _error = null;
    });

    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setPlaybackSpeed(_playbackSpeed);
      await controller.player.setVolume(_volumeLevel * 100);
      if (_preferredAudioLanguage != null) {
        final audio = controller.player.state.tracks.audio.where(
          (track) => track.language?.toLowerCase() == _preferredAudioLanguage!.toLowerCase(),
        );
        if (audio.isNotEmpty) await controller.player.setAudioTrack(audio.first);
      }
      if (_subtitlesDisabled) {
        await controller.player.setSubtitleTrack(mk.SubtitleTrack.no());
      } else if (_preferredSubtitleLanguage != null) {
        final subtitles = controller.player.state.tracks.subtitle.where(
          (track) => track.language?.toLowerCase() == _preferredSubtitleLanguage!.toLowerCase(),
        );
        if (subtitles.isNotEmpty) await controller.player.setSubtitleTrack(subtitles.first);
      }
      if (previousPosition != null && previousPosition > Duration.zero) {
        await controller.seekTo(previousPosition);
      } else {
        final saved = widget.library.progressFor(widget.anime.id);
        if (saved != null &&
            saved.episodeId == widget.episodes[_episodeIndex].id &&
            saved.positionSeconds > 5) {
          await controller.seekTo(Duration(seconds: saved.positionSeconds));
        }
      }
      controller.addListener(_handleControllerTick);
      if (wasPlaying || !isQualitySwitch) {
        await controller.play();
      }
      _scheduleHideControls();
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        _saveProgressSnapshot();
        widget.library.addWatchSeconds(10);
      });
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      final provider = source.provider.toLowerCase();
      final fallbackUrl = _selectedServer == null
          ? null
          : widget.serverRepository.embedUrlForServer(_selectedServer!.id);
      final isRavok = provider == 'ravok' ||
          (_selectedServer?.name.toLowerCase().contains('ravok') ?? false);
      if (isRavok && fallbackUrl != null && fallbackUrl.isNotEmpty) {
        _openEmbedFallback(fallbackUrl);
        return;
      }
      if (!_tryFallbackServer('Playback failed: $e')) {
        setState(() {
          _loading = false;
          _error = 'Playback failed: $e';
        }); _triggerAutoFallback();
      }
    }
  }

  Future<void> _enterPictureInPicture() async {
    if (!Platform.isAndroid) return;
    try {
      final available = await _floatingPip.isPipAvailable;
      if (!available) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Picture-in-picture is not available on this device.')),
          );
        }
        return;
      }
      await _floatingPip.enable(ImmediatePiP());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not enter picture-in-picture: $error')),
        );
      }
    }
  }

  Future<void> _loadApplicationBrightness() async {
    try {
      final value = await ScreenBrightness.instance.application;
      if (mounted) setState(() => _brightnessLevel = value.clamp(0.05, 1.0).toDouble());
    } catch (_) {}
  }

  void _setBrightness(double value) {
    final next = value.clamp(0.05, 1.0).toDouble();
    setState(() {
      _brightnessLevel = next;
      _levelHudLabel = 'Brightness ${(next * 100).round()}%';
    });
    unawaited(ScreenBrightness.instance.setApplicationScreenBrightness(next));
    _scheduleLevelHudHide();
  }

  void _setVolume(double value) {
    final next = value.clamp(0.0, 1.0).toDouble();
    setState(() {
      _volumeLevel = next;
      _levelHudLabel = 'Volume ${(next * 100).round()}%';
    });
    final player = _controller?.player;
    if (player != null) unawaited(player.setVolume(next * 100));
    _scheduleLevelHudHide();
  }

  void _scheduleLevelHudHide() {
    _levelHudTimer?.cancel();
    _levelHudTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _levelHudLabel = null);
    });
  }

  void _setSkipSeconds(int value) {
    setState(() => _skipSeconds = value);
    unawaited(widget.library.setDefaultSkipSeconds(value));
  }

  void _setFitMode(String mode) {
    setState(() {
      _fitMode = switch (mode) {
        'Fill' => _VideoFitMode.fill,
        '16:9' => _VideoFitMode.wide16x9,
        _ => _VideoFitMode.fit,
      };
    });
  }

  Future<void> _handleRuntimePlaybackError(
    MediaKitVideoController controller,
    String message,
  ) async {
    if (!mounted || _controller != controller) return;
    final position = controller.value.position;
    if (position > Duration.zero) {
      _saveProgressSnapshot();
    }
    await controller.pause();

    final provider = (_selectedSource?.provider ?? '').toLowerCase();
    final serverName = (_selectedServer?.name ?? '').toLowerCase();
    final isRavok = provider == 'ravok' || serverName.contains('ravok');
    final fallbackUrl = _selectedServer == null
        ? null
        : widget.serverRepository.embedUrlForServer(_selectedServer!.id);

    if (isRavok && fallbackUrl != null && fallbackUrl.isNotEmpty) {
      _openEmbedFallback(fallbackUrl);
      return;
    }

    if (!_tryFallbackServer('Playback error: $message')) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Playback failed: $message';
      });
    }
  }

  void _selectVideoTrack(mk.VideoTrack track) {
    final player = _controller?.player;
    if (player != null) unawaited(player.setVideoTrack(track));
    if (mounted) setState(() {});
  }

  void _selectAudioTrack(mk.AudioTrack track) {
    if (track.id == 'auto') {
      _preferredAudioLanguage = null;
    } else {
      _preferredAudioLanguage = track.language;
    }
    final player = _controller?.player;
    if (player != null) unawaited(player.setAudioTrack(track));
    if (mounted) setState(() {});
  }

  void _selectSubtitleTrack(mk.SubtitleTrack track) {
    if (track.id == 'no') {
      _subtitlesDisabled = true;
      _preferredSubtitleLanguage = null;
    } else if (track.id == 'auto') {
      _subtitlesDisabled = false;
      _preferredSubtitleLanguage = null;
    } else {
      _subtitlesDisabled = false;
      _preferredSubtitleLanguage = track.language;
    }
    final player = _controller?.player;
    if (player != null) unawaited(player.setSubtitleTrack(track));
    if (mounted) setState(() {});
  }

  void _openEmbedFallback(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'The selected provider returned an invalid player URL.';
        }); _triggerAutoFallback();
      }
      return;
    }
    _controller?.pause();
    setState(() {
      _embedUrl = uri.toString();
      _showEmbedFallback = true;
      _embedLoading = true;
      _embedError = null;
      _embedController = null;
      _captureClaimed = false;
      _sources = const [];
      _selectedSource = null;
      _loading = false;
      _error = null;
      _statusText = 'Opening embedded player…';
    });
  }

  Future<void> _captureProviderMedia(
    String rawUrl,
    Map<String, String> requestHeaders,
  ) async {
    if (!mounted || !_showEmbedFallback || _captureClaimed ||
        !ProviderPlaybackResolver.isCapturableProviderMediaUrl(rawUrl)) {
      return;
    }
    _captureClaimed = true;
    try {
      final pageUri = Uri.tryParse(_embedUrl ?? '');
      final mediaUri = Uri.tryParse(rawUrl);
      if (pageUri == null || mediaUri == null) {
        _captureClaimed = false;
        return;
      }
      String? header(String name) {
        for (final entry in requestHeaders.entries) {
          if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
        }
        return null;
      }

      var cookie = header('Cookie');
      if (cookie == null || cookie.isEmpty) {
        final cookies = await CookieManager.instance().getCookies(
          url: WebUri(mediaUri.toString()),
        );
        cookie = cookies.map((item) => '${item.name}=${item.value}').join('; ');
      }
      final headers = <String, String>{
        'User-Agent': header('User-Agent') ??
            'Mozilla/5.0 (Linux; Android 13; Pixel 7 Pro) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
        'Accept': header('Accept') ??
            'application/vnd.apple.mpegurl,application/x-mpegURL,application/dash+xml,video/*,*/*',
        'Referer': pageUri.toString(),
        'Origin': pageUri.origin,
        if (cookie.isNotEmpty) 'Cookie': cookie,
      };

      final sources = await PlaybackQualityResolver.resolveAllQualities(
        mediaUri.toString(),
        serverHeaders: headers,
      );
      final playable = sources
          .where((source) => !source.isEmbed && source.url.isNotEmpty)
          .toList(growable: false);
      if (!mounted) return;
      if (playable.isEmpty) {
        _captureClaimed = false;
        return;
      }

      setState(() {
        _sources = playable;
        _showEmbedFallback = false;
        _embedUrl = null;
        _embedError = null;
        _embedLoading = false;
      });
      await _playSource(playable.first, isQualitySwitch: false);
    } catch (_) {
      _captureClaimed = false;
    }
  }

  void _saveProgressSnapshot() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final ep = widget.episodes[_episodeIndex];
    widget.library.saveProgress(WatchProgress(
      anime: widget.anime,
      episodeId: ep.id,
      episodeNumber: ep.number,
      positionSeconds: controller.value.position.inSeconds,
      durationSeconds: controller.value.duration.inSeconds,
      updatedAtMillis: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  void _cycleSpeed() {
    const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    final nextIdx = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    final next = speeds[nextIdx];
    setState(() => _playbackSpeed = next);
    _controller?.setPlaybackSpeed(next);
    _scheduleHideControls();
  }

  void _cycleFit() {
    setState(() {
      _fitMode = switch (_fitMode) {
        _VideoFitMode.fit => _VideoFitMode.fill,
        _VideoFitMode.fill => _VideoFitMode.wide16x9,
        _VideoFitMode.wide16x9 => _VideoFitMode.fit,
      };
    });
    _scheduleHideControls();
  }

  void _openSideSheet(int tab) {
    _hideTimer?.cancel();
    final size = MediaQuery.sizeOf(context);
    if (size.height >= size.width) {
      unawaited(showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => SizedBox(
          height: (size.height * 0.78).clamp(360.0, 680.0).toDouble(),
          width: double.infinity,
          child: PlayerSideSheet(
            initialTab: tab,
            episodes: widget.episodes,
            currentEpisodeIndex: _episodeIndex,
            servers: _servers,
            selectedServer: _selectedServer,
            sources: _sources,
            selectedSource: _selectedSource,
            videoTracks: _controller?.player.state.tracks.video ?? const [],
            selectedVideoTrackId: _controller?.player.state.track.video.id,
            onVideoTrackSelected: _selectVideoTrack,
            audioTracks: _controller?.player.state.tracks.audio ?? const [],
            subtitleTracks: _controller?.player.state.tracks.subtitle ?? const [],
            selectedAudioTrackId: _controller?.player.state.track.audio.id,
            selectedSubtitleTrackId: _controller?.player.state.track.subtitle.id,
            onAudioTrackSelected: _selectAudioTrack,
            onSubtitleTrackSelected: _selectSubtitleTrack,

            brightness: _brightnessLevel,

            volume: _volumeLevel,

            skipSeconds: _skipSeconds,

            fitMode: _fitLabel,

            autoPlay: widget.library.autoplayNext,


            embedMode: _showEmbedFallback,

            onBrightnessChanged: _setBrightness,

            onVolumeChanged: _setVolume,

            onSkipSecondsChanged: _setSkipSeconds,

            onFitModeChanged: _setFitMode,

            onAutoPlayChanged: (value) => unawaited(widget.library.setAutoplayNext(value)),
             onEpisodeSelected: (index) {
              Navigator.of(sheetContext).pop();
              _saveProgressSnapshot();
              setState(() => _episodeIndex = index);
              _loadEpisode();
            },
            onServerSelected: (server) {
              Navigator.of(sheetContext).pop();
              _selectServer(server);
            },
            onSourceSelected: (source) {
              Navigator.of(sheetContext).pop();
              _playSource(source, isQualitySwitch: true);
            },
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      ));
      return;
    }
    setState(() {
      _sideSheetTab = tab;
      _showSideSheet = true;
    });
  }

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          (_controller?.value.isPlaying ?? false) &&
          !_showSideSheet &&
          !_isLocked) {
        setState(() => _showControls = false);
      }
    });
  }

  void _seekRelative(Duration delta, {bool showRipple = false}) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final target = controller.value.position + delta;
    final duration = controller.value.duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (duration > Duration.zero && target > duration ? duration : target);
    controller.seekTo(clamped);
    if (showRipple) {
      final secs = delta.inSeconds.abs();
      _rippleTimer?.cancel();
      setState(() {
        _seekRippleLeft = delta.isNegative;
        _seekRippleLabel = delta.isNegative ? '-${secs}s' : '+${secs}s';
      });
      _rippleTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _seekRippleLabel = null);
      });
    }
    _scheduleHideControls();
  }

  void _toggleFullscreen() {
    setState(() => _isFullscreen = !_isFullscreen);
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      _exitFullscreenSystemUi();
    }
  }

  void _exitFullscreenSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  String _formatPlayerTime(Duration duration) {
    final seconds = duration.inSeconds;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainder = seconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = remainder.toString().padLeft(2, '0');
    return hours > 0 ? '${hours}:${mm}:${ss}' : '${mm}:${ss}';
  }

  Widget _buildBackdrop() {
    final posterUrl = (widget.anime.bannerUrl != null &&
            widget.anime.bannerUrl!.trim().isNotEmpty)
        ? widget.anime.bannerUrl!
        : widget.anime.posterUrl;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (posterUrl.trim().isNotEmpty)
          CachedNetworkImage(
            imageUrl: posterUrl,
            fit: BoxFit.cover,
            errorWidget: (_, __, ___) => const ColoredBox(color: AppTheme.bg),
          )
        else
          const ColoredBox(color: AppTheme.bg),
        BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 1.1,
                colors: [
                  Color(0x66060608),
                  Color(0xCC060608),
                  Color(0xF2060608),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoSurface(MediaKitVideoController controller) {
    final size = controller.value.size;
    final videoWidget = Video(
      controller: controller.videoController,
      controls: NoVideoControls,
    );

    return switch (_fitMode) {
      _VideoFitMode.fit => Center(
          child: AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: videoWidget,
          ),
        ),
      _VideoFitMode.fill => SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width > 0 ? size.width : 1280,
              height: size.height > 0 ? size.height : 720,
              child: videoWidget,
            ),
          ),
        ),
      _VideoFitMode.wide16x9 => Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: size.width > 0 ? size.width : 1280,
                height: size.height > 0 ? size.height : 720,
                child: videoWidget,
              ),
            ),
          ),
        ),
    };
  }

  Widget _buildPortraitDetails(EpisodeItem episode) {
    final nextIndex = _episodeIndex + 1;
    final nextEpisode = nextIndex < widget.episodes.length ? widget.episodes[nextIndex] : null;
    final serverName = _selectedServer?.name ?? 'Auto select';
    return ColoredBox(
      color: AppTheme.bg,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Row(children: [
            Container(width: 7, height: 7, decoration: const BoxDecoration(color: AppTheme.success, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            const Text('NOW PLAYING', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
            const Spacer(),
            if (_selectedServer != null) _PlayerStatusPill(icon: Icons.dns_rounded, label: serverName),
          ]),
          const SizedBox(height: 12),
          Text(widget.anime.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 21, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.55)),
          const SizedBox(height: 5),
          Text(episode.displayTitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.35)),
          const SizedBox(height: 18),
          Column(
            children: [
              Row(children: [
                Expanded(child: _PlayerActionTile(icon: Icons.playlist_play_rounded, title: 'Episodes', subtitle: '${widget.episodes.length} available', onTap: () => _openSideSheet(0))),
                const SizedBox(width: 9),
                Expanded(child: _PlayerActionTile(icon: Icons.dns_rounded, title: 'Servers', subtitle: serverName, onTap: () => _openSideSheet(1))),
              ]),
              const SizedBox(height: 9),
              Row(children: [
                Expanded(child: _PlayerActionTile(icon: Icons.high_quality_rounded, title: 'Quality', subtitle: _selectedSource?.quality ?? 'Auto', onTap: () => _openSideSheet(2))),
                const SizedBox(width: 9),
                Expanded(child: _PlayerActionTile(icon: Icons.translate_rounded, title: 'Language', subtitle: _selectedServer?.type.toUpperCase() ?? 'SUB / DUB', onTap: () => _openSideSheet(3))),
              ]),
            ],
          ),
          if (_selectedSource != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: AppTheme.surface, borderRadius: BorderRadius.circular(13), border: Border.all(color: AppTheme.border)),
              child: Row(children: [
                const Icon(Icons.graphic_eq_rounded, color: AppTheme.primarySoft, size: 18),
                const SizedBox(width: 9),
                Expanded(child: Text('${_selectedSource!.provider} · ${_selectedSource!.format.name.toUpperCase()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11, fontWeight: FontWeight.w700))),
                Text(_selectedSource!.quality, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 11, fontWeight: FontWeight.w800)),
              ]),
            ),
          ],
          if (_error != null && !_loading) ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(color: AppTheme.danger.withValues(alpha: .07), borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.danger.withValues(alpha: .3))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Row(children: [Icon(Icons.error_outline_rounded, color: AppTheme.danger, size: 18), SizedBox(width: 8), Text('Playback interrupted', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w800))]),
                const SizedBox(height: 7),
                Text(_error!, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.35)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, children: [
                  FilledButton.tonalIcon(onPressed: _loadEpisode, icon: const Icon(Icons.refresh_rounded, size: 17), label: const Text('Retry')),
                  OutlinedButton.icon(onPressed: () => _openSideSheet(1), icon: const Icon(Icons.dns_rounded, size: 17), label: const Text('Change server')),
                ]),
              ]),
            ),
          ],
          if (nextEpisode != null) ...[
            const SizedBox(height: 24),
            const Text('UP NEXT', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.4)),
            const SizedBox(height: 10),
            Material(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(17),
              child: InkWell(
                onTap: () {
                  _saveProgressSnapshot();
                  setState(() => _episodeIndex = nextIndex);
                  _loadEpisode();
                },
                borderRadius: BorderRadius.circular(17),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), border: Border.all(color: AppTheme.border)),
                  child: Row(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: CachedNetworkImage(
                        imageUrl: widget.anime.posterUrl,
                        width: 92,
                        height: 60,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => const SizedBox(width: 92, height: 60, child: ColoredBox(color: AppTheme.surfaceHigh, child: Icon(Icons.movie_outlined, color: AppTheme.textSecondary))),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('EPISODE ${nextEpisode.number}', style: const TextStyle(color: AppTheme.primarySoft, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1)),
                      const SizedBox(height: 4),
                      Text(nextEpisode.displayTitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
                    ])),
                    const SizedBox(width: 8),
                    const Icon(Icons.play_circle_fill_rounded, color: AppTheme.primary, size: 30),
                  ]),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ep = widget.episodes[_episodeIndex];
    final controller = _controller;
    final initialized = controller != null && controller.value.isInitialized;
    final skipSeconds = _skipSeconds;
    final skipDur = Duration(seconds: skipSeconds);
    final hasNextEpisode = _episodeIndex < widget.episodes.length - 1;
    final showUpNext = initialized && hasNextEpisode && !_upNextDismissed &&
        !_showEmbedFallback && (_showUpNextBanner || _upNextCountdown > 0);

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final portraitMode = constraints.maxHeight >= constraints.maxWidth;
          final stage = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _isFullscreen && !_isLocked && !_showEmbedFallback
          ? (details) {
              final width = constraints.maxWidth;
              _gestureSide = details.localPosition.dx < width * 0.5 ? -1 : 1;
            }
          : null,
      onVerticalDragUpdate: _isFullscreen && !_isLocked && !_showEmbedFallback
          ? (details) {
              final delta = -details.delta.dy / (constraints.maxHeight * 0.72).clamp(1.0, double.infinity);
              if (_gestureSide < 0) _setBrightness(_brightnessLevel + delta);
              if (_gestureSide > 0) _setVolume(_volumeLevel + delta);
            }
          : null,
      onHorizontalDragStart: !_isLocked && !_showEmbedFallback
          ? (_) {
              _scrubStartPosition = _controller?.value.position ?? Duration.zero;
              _scrubPreviewPosition = _scrubStartPosition;
              _gestureAccumDx = 0;
            }
          : null,
      onHorizontalDragUpdate: !_isLocked && !_showEmbedFallback
          ? (details) {
              final controller = _controller;
              if (controller == null || controller.value.duration <= Duration.zero) return;
              _gestureAccumDx += details.delta.dx;
              final deltaMs = (_gestureAccumDx / constraints.maxWidth * 90000).round();
              final durationMs = controller.value.duration.inMilliseconds;
              final startMs = (_scrubStartPosition ?? Duration.zero).inMilliseconds;
              final targetMs = (startMs + deltaMs).clamp(0, durationMs).toInt();
              setState(() => _scrubPreviewPosition = Duration(milliseconds: targetMs));
            }
          : null,
      onHorizontalDragEnd: !_isLocked && !_showEmbedFallback
          ? (_) {
              final target = _scrubPreviewPosition;
              if (target != null) _controller?.seekTo(target);
              setState(() {
                _scrubPreviewPosition = null;
                _scrubStartPosition = null;
              });
            }
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Always render blurred poster/banner backdrop for zero black flash
          _buildBackdrop(),

          // Fade in real decoded first frame smoothly
          AnimatedOpacity(
            opacity: initialized ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
            child: initialized
                ? _buildVideoSurface(controller)
                : const SizedBox.shrink(),
          ),

          if (_showEmbedFallback && _embedUrl != null)
            Positioned.fill(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  InAppWebView(
                    key: ValueKey(_embedUrl),
                    initialUrlRequest: URLRequest(url: WebUri(_embedUrl!)),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      databaseEnabled: true,
                      mediaPlaybackRequiresUserGesture: false,
                      loadsImagesAutomatically: true,
                      javaScriptCanOpenWindowsAutomatically: false,
                      supportMultipleWindows: false,
                      useWideViewPort: true,
                      loadWithOverviewMode: true,
                      allowFileAccess: false,
                      allowContentAccess: true,
                      mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                      thirdPartyCookiesEnabled: true,
                      useShouldInterceptRequest: true,
                      userAgent: 'Mozilla/5.0 (Linux; Android 13; Pixel 7 Pro) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
                    ),
                    onWebViewCreated: (controller) {
                      _embedController = controller;
                    },
                    onLoadResource: (controller, resource) {
                      unawaited(_captureProviderMedia(resource.url.toString(), const <String, String>{}));
                    },
                    shouldInterceptRequest: (controller, request) async {
                      if ((request.method ?? 'GET').toUpperCase() == 'GET') {
                        unawaited(_captureProviderMedia(
                          request.url.toString(),
                          request.headers ?? const <String, String>{},
                        ));
                      }
                      return null;
                    },
                    onLoadStart: (controller, url) {
                      if (mounted) setState(() {
                        _embedLoading = true;
                        _embedError = null;
                      });
                    },
                    onLoadStop: (controller, url) {
                      if (mounted) setState(() => _embedLoading = false);
                    },
                    onReceivedError: (controller, request, error) {
                      if (request.isForMainFrame == true && mounted) {
                        setState(() {
                          _embedLoading = false;
                          _embedError = error.description;
                        });
                      }
                    },
                    onReceivedHttpError: (controller, request, response) {
                      if (request.isForMainFrame == true &&
                          response.statusCode != null &&
                          response.statusCode! >= 400 &&
                          mounted) {
                        setState(() {
                          _embedLoading = false;
                          _embedError = 'Player server returned HTTP ${response.statusCode}.';
                        });
                      }
                    },
                  ),
                  if (_embedLoading)
                    const Align(
                      alignment: Alignment.topCenter,
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        color: AppTheme.primary,
                        backgroundColor: Colors.transparent,
                      ),
                    ),
                  if (_embedError != null)
                    Center(
                      child: Container(
                        margin: const EdgeInsets.all(24),
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: AppTheme.bg.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.web_asset_off_rounded, color: AppTheme.primarySoft, size: 32),
                            const SizedBox(height: 10),
                            const Text('Embedded player failed', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            Text(_embedError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _embedLoading = true;
                                  _embedError = null;
                                  _captureClaimed = false;
                                });
                                _embedController?.reload();
                              },
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Reload player'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),

          if (_showEmbedFallback)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                      ),
                      Expanded(
                        child: Text(
                          _embedLoading ? 'Connecting to provider…' : 'Embedded player · capturing stream',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Episodes',
                        onPressed: () => _openSideSheet(0),
                        icon: const Icon(Icons.list_rounded, color: Colors.white),
                      ),
                      IconButton(
                        tooltip: 'Servers',
                        onPressed: () => _openSideSheet(1),
                        icon: const Icon(Icons.dns_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Gesture layer (tap to toggle HUD, double-tap left/right to seek)
          if (!_isLocked && !_showEmbedFallback)
            Positioned.fill(
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () {
                        setState(() => _showControls = !_showControls);
                        if (_showControls) _scheduleHideControls();
                      },
                      onDoubleTap: () => _seekRelative(-skipDur, showRipple: true),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () {
                        setState(() => _showControls = !_showControls);
                        if (_showControls) _scheduleHideControls();
                      },
                      onDoubleTap: () => _seekRelative(skipDur, showRipple: true),
                    ),
                  ),
                ],
              ),
            ),

          // Double-tap seek ripple indicator
          if (_seekRippleLabel != null)
            Align(
              alignment: _seekRippleLeft
                  ? const Alignment(-0.55, 0.0)
                  : const Alignment(0.55, 0.0),
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.bg.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: AppTheme.primary.withValues(alpha: 0.65),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.primary.withValues(alpha: 0.35),
                        blurRadius: 18,
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _seekRippleLeft
                            ? Icons.fast_rewind_rounded
                            : Icons.fast_forward_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _seekRippleLabel!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (_levelHudLabel != null || _scrubPreviewPosition != null)
            Center(
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.6)),
                  ),
                  child: Text(
                    _scrubPreviewPosition != null
                        ? '${_formatPlayerTime(_scrubPreviewPosition!)}'
                        : _levelHudLabel ?? '',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),

          if (showUpNext)
            Positioned(
              left: 18,
              right: 18,
              bottom: 82,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.bg.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.primary.withValues(alpha: 0.5)),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 18)],
                ),
                child: Row(
                  children: [
                    const Icon(Icons.skip_next_rounded, color: AppTheme.primarySoft, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _upNextCountdown > 0 ? 'UP NEXT · STARTING IN $_upNextCountdown' : 'UP NEXT',
                            style: const TextStyle(color: AppTheme.primarySoft, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.episodes[_episodeIndex + 1].displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _dismissUpNext,
                      child: const Text('Dismiss'),
                    ),
                    FilledButton(
                      onPressed: _advanceToNextEpisode,
                      child: const Text('Play'),
                    ),
                  ],
                ),
              ),
            ),

          // Frosted glass live stage loading pill
          if (_loading)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.bg.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AppTheme.primary.withValues(alpha: 0.45),
                        width: 0.9,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primary.withValues(alpha: 0.25),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppTheme.primarySoft,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            _statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Error overlay
          if (_error != null && !_loading && !portraitMode)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: AppTheme.bg.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppTheme.danger.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: AppTheme.danger,
                            size: 40,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _loadEpisode,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Retry'),
                              ),
                              if (_servers.isNotEmpty)
                                OutlinedButton.icon(
                                  onPressed: () => _openSideSheet(1),
                                  icon: const Icon(Icons.dns_rounded, size: 18),
                                  label: const Text('Choose server'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Screen lock mode floating unlock pill
          if (_isLocked)
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: SafeArea(
                child: Center(
                  child: Material(
                    color: AppTheme.bg.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _isLocked = false;
                          _showControls = true;
                        });
                        _scheduleHideControls();
                      },
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: AppTheme.primary.withValues(alpha: 0.65),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.primary.withValues(alpha: 0.3),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.lock_rounded,
                              color: AppTheme.primarySoft,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Tap to unlock',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Cinema HUD Controls
          if (!_isLocked && _showControls && initialized)
            PlayerControls(
              controller: controller,
              title: widget.anime.title,
              subtitle: ep.displayTitle,
              serverLabel: _selectedServer?.name,
              isFullscreen: _isFullscreen,
              hasNextEpisode: _episodeIndex < widget.episodes.length - 1,
              playbackSpeed: _playbackSpeed,
              qualityLabel: _selectedSource?.quality ?? 'Auto',
              fitLabel: _fitLabel,
              skipSeconds: skipSeconds,
              onBack: () => Navigator.of(context).pop(),
              onTogglePlay: () {
                if (controller.value.isPlaying) {
                  controller.pause();
                } else {
                  controller.play();
                  _scheduleHideControls();
                }
                setState(() {});
              },
              onSeekRelative: (delta) => _seekRelative(delta),
              onToggleFullscreen: _toggleFullscreen,
              onOpenSideSheet: () => _openSideSheet(0),
              onOpenEpisodesSheet: () => _openSideSheet(0),
              onOpenServersSheet: () => _openSideSheet(1),
              onOpenQuality: () => _openSideSheet(2),
              onOpenLanguage: () => _openSideSheet(3),
              onOpenSettings: () => _openSideSheet(4),
              onOpenPip: Platform.isAndroid ? _enterPictureInPicture : null,
              onCycleSpeed: _cycleSpeed,
              onCycleFit: _cycleFit,
              onLockControls: () {
                _hideTimer?.cancel();
                setState(() {
                  _isLocked = true;
                  _showControls = false;
                  _showSideSheet = false;
                });
              },
              onNextEpisode: _advanceToNextEpisode,
            ),

          // Frosted-glass Side Sheet
          if (_showSideSheet && !_isLocked)
            Align(
              alignment: Alignment.centerRight,
              child: PlayerSideSheet(
                initialTab: _sideSheetTab,
                episodes: widget.episodes,
                currentEpisodeIndex: _episodeIndex,
                servers: _servers,
                selectedServer: _selectedServer,
                sources: _sources,
                selectedSource: _selectedSource,
                videoTracks: _controller?.player.state.tracks.video ?? const [],
                selectedVideoTrackId: _controller?.player.state.track.video.id,
                onVideoTrackSelected: _selectVideoTrack,
                audioTracks: _controller?.player.state.tracks.audio ?? const [],
                subtitleTracks: _controller?.player.state.tracks.subtitle ?? const [],
                selectedAudioTrackId: _controller?.player.state.track.audio.id,
                selectedSubtitleTrackId: _controller?.player.state.track.subtitle.id,
                onAudioTrackSelected: _selectAudioTrack,
                onSubtitleTrackSelected: _selectSubtitleTrack,

                brightness: _brightnessLevel,

                volume: _volumeLevel,

                skipSeconds: _skipSeconds,

                fitMode: _fitLabel,

                autoPlay: widget.library.autoplayNext,


                embedMode: _showEmbedFallback,

                onBrightnessChanged: _setBrightness,

                onVolumeChanged: _setVolume,

                onSkipSecondsChanged: _setSkipSeconds,

                onFitModeChanged: _setFitMode,

                onAutoPlayChanged: (value) => unawaited(widget.library.setAutoplayNext(value)),
                 onEpisodeSelected: (idx) {
                  setState(() {
                    _showSideSheet = false;
                    _episodeIndex = idx;
                  });
                  _saveProgressSnapshot();
                  _loadEpisode();
                },
                onServerSelected: (s) {
                  setState(() => _showSideSheet = false);
                  _selectServer(s);
                },
                onSourceSelected: (src) {
                  setState(() => _showSideSheet = false);
                  _playSource(src, isQualitySwitch: true);
                },
                onClose: () {
                  setState(() => _showSideSheet = false);
                  _scheduleHideControls();
                },
              ),
            ),
        ],
      ),
    );
          if (!portraitMode) return stage;
          return ColoredBox(
            color: AppTheme.bg,
            child: Column(
              children: [
                SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxWidth * 9 / 16,
                  child: stage,
                ),
                Expanded(child: _buildPortraitDetails(ep)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PlayerStatusPill extends StatelessWidget {
  const _PlayerStatusPill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 140),
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(color: AppTheme.surfaceHigh, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.border)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: AppTheme.primarySoft),
      const SizedBox(width: 5),
      Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 10, fontWeight: FontWeight.w700))),
    ]),
  );
}

class _PlayerActionTile extends StatelessWidget {
  const _PlayerActionTile({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppTheme.surface,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 76,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: AppTheme.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: AppTheme.primarySoft, size: 17),
          const Spacer(),
          Text(title, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 11, fontWeight: FontWeight.w800)),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 9, fontWeight: FontWeight.w500)),
        ]),
      ),
    ),
  );
}
