import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/api.dart';
import '../core/abyss_player.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

class WatchScreen extends StatefulWidget {
  const WatchScreen({
    super.key,
    required this.episode,
    this.playlist = const [],
    this.startIndex = 0,
    this.animeTitle = '',
    this.onEpisodeChanged,
  });
  final Anime episode;
  final List<Anime> playlist;
  final int startIndex;
  final String animeTitle;
  final ValueChanged<Anime>? onEpisodeChanged;
  @override
  State<WatchScreen> createState() => _WatchScreenState();
}

class _WatchScreenState extends State<WatchScreen> {
  Anime? currentEpisode;
  int currentIndex = 0;
  List<StreamChoice> streams = [];
  final TextEditingController serverFilterController = TextEditingController();
  String serverFilter = '';
  String serverSort = 'recommended';
  bool keepScreenAwake = true;
  StreamChoice? active;
  VideoPlayerController? controller;
  List<VideoAudioTrack> _hlsAudioTracks = const [];
  List<VideoTrack> _hlsVideoTracks = const [];
  AbyssLocalProxy? _abyssProxy;
  InAppWebViewController? webController;
  bool loadingStreams = true;
  bool loadingPlayer = false;
  bool webLoading = false;
  bool fullscreen = false;
  bool webFullscreen = false;
  GlobalKey _webViewKey = GlobalKey();
  bool locked = false;
  bool showControls = true;
  bool externalBusy = false;
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  String? errorMessage;
  String? _lastPlaybackError;
  Timer? hideTimer;
  bool _episodeEndedHandled = false;
  final Set<String> _attemptedServerUrls = <String>{};
  final Set<String> _failedServerUrls = <String>{};
  Duration _lastSavedPosition = Duration.zero;
  int _episodeLoadGeneration = 0;
  int _selectionGeneration = 0;
  bool _nativeHandoffInProgress = false;
  StreamChoice? _capturedFromEmbed;
  final Set<String> _capturedMediaUrls = <String>{};

  // Double-tap seek feedback.
  int seekFlash = 0; // -1 back, 0 none, 1 forward
  double _doubleTapFraction = .5;
  Timer? _seekFlashTimer;

  String _lastServerKey(Anime episode) => 'anisteam_last_server:${episode.url}';
  String _progressKey(Anime episode) => 'anisteam_progress:${episode.url}';

  Future<void> _saveLastServer(Anime episode, StreamChoice choice) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastServerKey(episode), choice.cacheKey);
    } catch (_) {}
  }

  Future<void> _saveProgress(Anime episode, Duration value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value <= Duration.zero) {
        await prefs.remove(_progressKey(episode));
      } else {
        await prefs.setInt(_progressKey(episode), value.inMilliseconds);
      }
    } catch (_) {}
  }

  String get _animeTitle =>
      widget.animeTitle.isNotEmpty ? widget.animeTitle : (currentEpisode?.title ?? 'AniSteam');
  List<StreamChoice> get _filteredStreams {
    final query = serverFilter.trim().toLowerCase();
    final visible = streams.where((choice) {
      if (query.isEmpty) return true;
      final host = Uri.tryParse(choice.url)?.host.toLowerCase() ?? '';
      return choice.title.toLowerCase().contains(query) ||
          choice.source.toLowerCase().contains(query) ||
          host.contains(query);
    }).toList();

    // A server is one entry. Resolutions returned by the same Abyss URL
    // remain available in the quality selector, never as duplicate servers.
    final grouped = <String, StreamChoice>{};
    for (final choice in visible) {
      final key = choice.url;
      final existing = grouped[key];
      if (existing == null) {
        grouped[key] = choice;
      } else if (choice.isAbyss) {
        final selected = active?.url == key ? active : null;
        if (selected != null) {
          grouped[key] = selected;
        } else if (!existing.isAbyss ||
            choice.abyssSource!.size > existing.abyssSource!.size) {
          grouped[key] = choice;
        }
      }
    }
    final servers = grouped.values.toList();
    switch (serverSort) {
      case 'name':
        servers.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case 'direct':
        servers.sort((a, b) => (b.isDirect ? 1 : 0).compareTo(a.isDirect ? 1 : 0));
        break;
      case 'embedded':
        servers.sort((a, b) => (a.isDirect ? 1 : 0).compareTo(b.isDirect ? 1 : 0));
        break;
      case 'recommended':
      default:
        break;
    }
    return servers;
  }

   bool get _hasPlaylist => widget.playlist.isNotEmpty;
  bool get _hasPrevious => _hasPlaylist && currentIndex > 0;
  bool get _hasNext => _hasPlaylist && currentIndex < widget.playlist.length - 1;

  @override
  void initState() {
    super.initState();
    currentEpisode = widget.episode;
    currentIndex = widget.startIndex;
    _loadPlaybackSettingsAndPlay();
  }

  Future<void> _loadPlaybackSettingsAndPlay() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      keepScreenAwake = prefs.getBool('keep_screen_awake') ?? true;
    } catch (_) {}
    if (!mounted) return;
    if (keepScreenAwake) {
      try {
        await WakelockPlus.enable();
      } catch (_) {}
    }
    await _loadEpisode(widget.episode, index: widget.startIndex);
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    _seekFlashTimer?.cancel();
    serverFilterController.dispose();
    try {
      unawaited(WakelockPlus.disable());
    } catch (_) {}
    final old = controller;
    final episode = currentEpisode;
    if (old != null &&
        episode != null &&
        old.value.isInitialized &&
        old.value.position > Duration.zero &&
        old.value.position < old.value.duration * .92) {
      unawaited(_saveProgress(episode, old.value.position));
    }
    if (old != null) {
      old.removeListener(_onVideoTick);
      old.dispose();
    }
    final proxy = _abyssProxy;
    _abyssProxy = null;
    if (proxy != null) unawaited(proxy.close());
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _loadEpisode(Anime episode, {int? index}) async {
    final loadGeneration = ++_episodeLoadGeneration;
    ++_selectionGeneration;
    hideTimer?.cancel();
    _attemptedServerUrls.clear();
    _failedServerUrls.clear();
    _capturedMediaUrls.clear();
    _capturedFromEmbed = null;
    _nativeHandoffInProgress = false;
    _lastSavedPosition = Duration.zero;
    _lastPlaybackError = null;
    widget.onEpisodeChanged?.call(Anime(
      title: episode.title,
      url: episode.url,
      image: episode.image,
      description: episode.description,
      source: episode.source,
      seriesTitle: widget.animeTitle.isNotEmpty ? widget.animeTitle : episode.seriesTitle,
    ));
    final old = controller;
    controller = null;
    if (old != null) {
      old.removeListener(_onVideoTick);
      await old.dispose();
    }
    final previousProxy = _abyssProxy;
    _abyssProxy = null;
    if (previousProxy != null) {
      try { await previousProxy.close(); } catch (_) {}
    }
    if (!mounted || loadGeneration != _episodeLoadGeneration) return;
    serverFilterController.clear();
    setState(() {
      currentEpisode = episode;
      if (index != null) currentIndex = index;
      serverFilter = '';
      streams = [];
      active = null;
      _hlsAudioTracks = const [];
      _hlsVideoTracks = const [];
      webController = null;
      loadingStreams = true;
      loadingPlayer = false;
      webLoading = false;
      errorMessage = null;
      position = Duration.zero;
      duration = Duration.zero;
      _episodeEndedHandled = false;
      showControls = true;
    });
    try {
      final result = await AniApi.streams(episode);
      if (!mounted || loadGeneration != _episodeLoadGeneration) return;
      setState(() {
        streams = result;
        loadingStreams = false;
      });
      if (result.isEmpty) {
        setState(() => errorMessage = 'No playable servers were found for this episode.');
        return;
      }
      final pool = result;
      StreamChoice? remembered;
      try {
        final prefs = await SharedPreferences.getInstance();
        final lastUrl = prefs.getString(_lastServerKey(episode));
        for (final option in pool) {
          if (option.cacheKey == lastUrl) {
            remembered = option;
            break;
          }
        }
      } catch (_) {}
      if (!mounted || loadGeneration != _episodeLoadGeneration) return;
      final preferred = remembered ?? pool.firstWhere((item) => item.isDirect, orElse: () => pool.first);
      await _selectStream(preferred);
    } catch (e) {
      if (mounted && loadGeneration == _episodeLoadGeneration) {
        final detail = e.toString().replaceFirst('Exception: ', '').trim();
        setState(() {
          loadingStreams = false;
          loadingPlayer = false;
          webLoading = false;
          errorMessage = detail.isEmpty
              ? 'Server discovery failed. Refresh the server list and try again.'
              : 'Server discovery failed: $detail';
        });
      }
    }
  }

  Future<void> _selectStream(
    StreamChoice choice, {
    bool userInitiated = false,
    Duration? resumePosition,
    bool resumePlayback = true,
  }) async {
    final selectionGeneration = ++_selectionGeneration;
    // A failed discovery-time extraction must not silently send an
    // AbyssPlayer selection to the embedded WebView. Retry extraction at the
    // moment the user selects that server, then hand the resulting MP4 source
    // to the native player.
    if (!choice.isAbyss && AbyssPlayerResolver.supports(choice.url)) {
      if (!mounted) return;
      setState(() {
        active = choice;
        loadingPlayer = true;
        webLoading = false;
        errorMessage = null;
      });
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        if (!mounted || selectionGeneration != _selectionGeneration) return;
        final nativeChoices = qualities.map((quality) => StreamChoice(
          title: '${choice.title} · ${quality.label}',
          url: choice.url,
          source: choice.source,
          type: 'abyss',
          language: choice.language,
          abyssSource: quality,
        )).toList();
        setState(() {
          streams = [
            ...streams.where((item) => item.url != choice.url),
            ...nativeChoices,
          ];
        });
        final selected = nativeChoices.last;
        await _selectStream(
          selected,
          userInitiated: userInitiated,
          resumePosition: resumePosition,
          resumePlayback: resumePlayback,
        );
      } catch (error) {
        if (!mounted) return;
        setState(() {
          loadingPlayer = false;
          webLoading = false;
          errorMessage = 'Abyss extraction failed: ${error.toString().replaceFirst('Exception: ', '')}';
        });
      }
      return;
    }

    if (userInitiated) {
      _attemptedServerUrls.remove(choice.cacheKey);
      _failedServerUrls.remove(choice.cacheKey);
    }
    if (!_attemptedServerUrls.add(choice.cacheKey) && !userInitiated) return;
    final old = controller;
    controller = null;
    if (old != null) {
      old.removeListener(_onVideoTick);
      await old.dispose();
    }
    final previousProxy = _abyssProxy;
    _abyssProxy = null;
    if (previousProxy != null) await previousProxy.close();
    webController = null;
    if (active?.url != choice.url) _webViewKey = GlobalKey();
    if (!mounted) return;
    setState(() {
      active = choice;
      _hlsAudioTracks = const [];
      _hlsVideoTracks = const [];
      loadingPlayer = choice.isDirect;
      webLoading = !choice.isDirect;
      errorMessage = null;
      position = Duration.zero;
      duration = Duration.zero;
      showControls = true;
      _episodeEndedHandled = false;
    });

    if (!choice.isDirect) {
      // Keep the provider page in WebView. Public media URLs are detected
      // client-side through onLoadResource and promoted to the native player.
      _scheduleHide();
      return;
    }

    try {
      late final Uri playbackUri;
      if (choice.abyssSource != null) {
        final proxy = await AbyssLocalProxy.start(choice.abyssSource!);
        _abyssProxy = proxy;
        playbackUri = proxy.uri;
      } else {
        final uri = Uri.tryParse(choice.url);
        if (uri == null || !uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) {
          throw Exception('Invalid media URL');
        }
        playbackUri = uri;
      }
      final hls = choice.isHls;
      final referer = _capturedFromEmbed?.url;
      final requestHeaders = referer == null
          ? const <String, String>{}
          : <String, String>{
              'Referer': referer,
              'User-Agent': 'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
            };
      final next = VideoPlayerController.networkUrl(
        playbackUri,
        formatHint: hls ? VideoFormat.hls : null,
        httpHeaders: requestHeaders,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
      );
      controller = next;
      await next.initialize().timeout(const Duration(seconds: 40));
      if (hls) unawaited(_refreshHlsTracks(next));
      if (!mounted || controller != next || selectionGeneration != _selectionGeneration) {
        await next.dispose();
        return;
      }
      final episode = currentEpisode ?? widget.episode;
      if (resumePosition != null) {
        final target = resumePosition < next.value.duration
            ? resumePosition
            : next.value.duration;
        if (target > Duration.zero) {
          await next.seekTo(target);
          _lastSavedPosition = target;
        }
      } else {
        try {
          final prefs = await SharedPreferences.getInstance();
          final savedMs = prefs.getInt(_progressKey(episode)) ?? 0;
          final savedPosition = Duration(milliseconds: savedMs);
          if (savedMs > 0 && savedPosition < next.value.duration * .92) {
            await next.seekTo(savedPosition);
            _lastSavedPosition = savedPosition;
          } else if (savedMs > 0) {
            await prefs.remove(_progressKey(episode));
          }
        } catch (_) {}
      }
      next.addListener(_onVideoTick);
      await next.setPlaybackSpeed(speed);
      if (resumePlayback) {
        await next.play();
      }
      await _saveLastServer(episode, choice);
      // Fix: the screen can be closed while the awaits above are in flight.
      if (!mounted || controller != next) return;
      setState(() => loadingPlayer = false);
      _scheduleHide();
    } catch (error) {
      if (selectionGeneration != _selectionGeneration) return;
      _lastPlaybackError = error.toString().replaceFirst('Exception: ', '').replaceFirst('HttpException: ', '');
      _failedServerUrls.add(choice.cacheKey);
      final failedController = controller;
      controller = null;
      final failedProxy = _abyssProxy;
      _abyssProxy = null;
      if (failedProxy != null) await failedProxy.close();
      if (failedController != null) {
        try {
          failedController.removeListener(_onVideoTick);
          await failedController.dispose();
        } catch (_) {}
      }

      // If a WebView-discovered URL cannot be played natively, restore the
      // original provider page instead of leaving the user on a dead player.
      if (choice.source == 'WebView capture' && _capturedFromEmbed != null && mounted) {
        final fallback = _capturedFromEmbed!;
        _capturedFromEmbed = null;
        _attemptedServerUrls.remove(fallback.cacheKey);
        setState(() {
          active = fallback;
          loadingPlayer = false;
          webLoading = true;
          errorMessage = null;
          _webViewKey = GlobalKey();
        });
        return;
      }

      // AV1/high-bit-depth renditions can exceed the Android device decoder's
      // capabilities. Retry the next lower Abyss rendition automatically
      // before declaring the server unusable.
      if (choice.abyssSource != null && mounted) {
        final lowerQualities = streams.where((item) =>
          item.isAbyss &&
          item.url == choice.url &&
          item.abyssSource!.size < choice.abyssSource!.size &&
          !_attemptedServerUrls.contains(item.cacheKey) &&
          !_failedServerUrls.contains(item.cacheKey),
        ).toList()
          ..sort((a, b) => b.abyssSource!.size.compareTo(a.abyssSource!.size));
        if (lowerQualities.isNotEmpty) {
          final fallback = lowerQualities.first;
          setState(() {
            active = fallback;
            loadingPlayer = true;
            webLoading = false;
            errorMessage = 'This quality is unsupported by your device. Trying ${fallback.abyssSource!.displayLabel}…';
          });
          await _selectStream(fallback);
          return;
        }
      }

      if (mounted) {
        setState(() {
          loadingPlayer = false;
          webLoading = false;
          errorMessage = 'This server failed: ${_lastPlaybackError ?? 'Unknown playback error'}. Choose another server manually using the server button.';
        });
      }
    }
  }

  Future<void> _tryNextServer() async {
    if (!mounted) return;
    final pool = streams;
    StreamChoice? next;
    for (final choice in pool) {
      if (!_attemptedServerUrls.contains(choice.cacheKey) && !_failedServerUrls.contains(choice.cacheKey)) {
        next = choice;
        break;
      }
    }
    final nextChoice = next;
    if (nextChoice == null) {
      setState(() {
        loadingPlayer = false;
        webLoading = false;
        errorMessage = _lastPlaybackError == null
            ? 'Every available server failed. Refresh the server list or try again later.'
            : 'Playback failed: ${_lastPlaybackError!.length > 180 ? _lastPlaybackError!.substring(0, 180) : _lastPlaybackError}. Check your connection or try another server.';
      });
      return;
    }
    setState(() {
      active = nextChoice;
      errorMessage = 'Trying another server: ${nextChoice.title}';
      loadingPlayer = nextChoice.isDirect;
      webLoading = !nextChoice.isDirect;
    });
    await _selectStream(nextChoice);
  }

  Future<void> _handleCurrentServerFailure() async {
    final failed = active;
    if (failed == null || !_failedServerUrls.add(failed.cacheKey)) return;
    final old = controller;
    controller = null;
    if (old != null) {
      try {
        old.removeListener(_onVideoTick);
        await old.dispose();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        loadingPlayer = false;
        webLoading = false;
        errorMessage = 'This server stopped playing. Choose another server manually using the server button.';
      });
    }
  }

  void _onVideoTick() {
    final c = controller;
    if (!mounted || c == null || !c.value.isInitialized) return;
    final value = c.value;
    if (value.hasError) {
      unawaited(_handleCurrentServerFailure());
      return;
    }
    final ended = value.position >= value.duration && value.duration > Duration.zero;
    setState(() {
      position = value.position;
      duration = value.duration;
    });
    final episode = currentEpisode ?? widget.episode;
    if (!ended && value.position - _lastSavedPosition >= const Duration(seconds: 15)) {
      _lastSavedPosition = value.position;
      unawaited(_saveProgress(episode, value.position));
    }
    if (ended && !_episodeEndedHandled) {
      _episodeEndedHandled = true;
      unawaited(_saveProgress(episode, Duration.zero));
      if (_hasNext) _playEpisode(currentIndex + 1);
    }
  }

  Future<void> _playEpisode(int index) async {
    if (!_hasPlaylist || index < 0 || index >= widget.playlist.length) return;
    await _loadEpisode(widget.playlist[index], index: index);
  }

  Future<void> _reloadPlayback() async {
    final choice = active;
    if (choice == null) {
      await _refreshServers();
      return;
    }
    if (!choice.isDirect && webController != null) {
      await webController!.reload();
    } else {
      await _selectStream(choice);
    }
  }

  Future<void> _refreshServers() async {
    final episode = currentEpisode;
    if (episode == null) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Refreshing available servers…')));
    await _loadEpisode(episode, index: currentIndex);
  }

  Future<void> _openExternal() async {
    final choice = active;
    if (choice == null || externalBusy) return;
    final shouldOpen = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open external player?'),
        content: const Text('AniSteam will hand this server link to Android so a compatible browser or video player can open it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open')),
        ],
      ),
    );
    if (shouldOpen != true || !mounted) return;
    setState(() => externalBusy = true);
    try {
      final uri = Uri.parse(choice.url);
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No compatible external app could open this link.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the external player.')));
      }
    } finally {
      if (mounted) setState(() => externalBusy = false);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (fullscreen) {
      await _leaveFullscreen();
    } else {
      await _enterFullscreen();
    }
  }

  Future<void> _enterFullscreen() async {
    if (!mounted || fullscreen) return;
    setState(() {
      fullscreen = true;
      showControls = true;
    });
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scheduleHide();
  }

  Future<void> _leaveFullscreen() async {
    if (!mounted || !fullscreen) return;
    setState(() {
      fullscreen = false;
      showControls = true;
    });
    await SystemChrome.setPreferredOrientations([]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scheduleHide();
  }

  /// Back press while an embedded page is fullscreen: exit that first.
  Future<void> _exitWebFullscreen() async {
    try {
      await webController?.evaluateJavascript(
        source: 'if(document.exitFullscreen){document.exitFullscreen();}'
            'else if(document.webkitExitFullscreen){document.webkitExitFullscreen();}',
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() => webFullscreen = false);
    await SystemChrome.setPreferredOrientations([]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _scheduleHide() {
    hideTimer?.cancel();
    if (locked || !showControls) return;
    hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && !locked && controller?.value.isPlaying == true) {
        setState(() => showControls = false);
      }
    });
  }

  void _toggleControls() {
    if (locked) return;
    setState(() => showControls = !showControls);
    _scheduleHide();
  }

  Future<void> _togglePlayPause() async {
    final c = controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
      if (mounted) setState(() => showControls = true);
    } else {
      await c.play();
      if (mounted) setState(() => showControls = true);
      _scheduleHide();
    }
  }

  void _flashSeek(int direction) {
    _seekFlashTimer?.cancel();
    setState(() => seekFlash = direction);
    _seekFlashTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) setState(() => seekFlash = 0);
    });
  }

  void _onDoubleTapSeek() {
    final c = controller;
    if (locked || c == null || !c.value.isInitialized) return;
    final forward = _doubleTapFraction >= .5;
    final target = c.value.position + Duration(seconds: forward ? 10 : -10);
    final end = c.value.duration;
    final clamped = target < Duration.zero ? Duration.zero : (target > end ? end : target);
    unawaited(c.seekTo(clamped));
    tapHaptic();
    _flashSeek(forward ? 1 : -1);
  }

  Future<void> _showSpeedPicker() async {
    final selected = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: surface,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Playback speed', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
                  .map((value) => ChoiceChip(
                        label: Text(value == 1.0 ? 'Normal' : '$value×'),
                        selected: speed == value,
                        onSelected: (_) => Navigator.pop(context, value),
                      ))
                  .toList(),
            ),
          ]),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => speed = selected);
    try {
      await controller?.setPlaybackSpeed(selected);
    } catch (_) {}
  }

  List<StreamChoice> get _activeAbyssQualities {
    final current = active;
    if (current == null || !current.isAbyss) return const [];
    return streams
        .where((item) => item.isAbyss && item.url == current.url)
        .toList()
      ..sort((a, b) => a.abyssSource!.size.compareTo(b.abyssSource!.size));
  }

  Future<void> _refreshHlsTracks(VideoPlayerController player) async {
    if (!player.value.isInitialized || !player.isAudioTrackSupportAvailable() && !player.isVideoTrackSupportAvailable()) {
      return;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final audio = player.isAudioTrackSupportAvailable()
            ? await player.getAudioTracks()
            : const <VideoAudioTrack>[];
        final video = player.isVideoTrackSupportAvailable()
            ? await player.getVideoTracks()
            : const <VideoTrack>[];
        if (!mounted || controller != player) return;
        if (audio.isNotEmpty || video.isNotEmpty || attempt == 2) {
          setState(() {
            _hlsAudioTracks = audio;
            _hlsVideoTracks = video;
          });
          return;
        }
      } catch (_) {
        if (attempt == 2) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!mounted || controller != player) return;
    }
  }

  String _audioTrackName(VideoAudioTrack track) {
    final label = track.label?.trim() ?? '';
    final language = track.language?.trim() ?? '';
    if (label.isNotEmpty && language.isNotEmpty && label.toLowerCase() != language.toLowerCase()) {
      return '$label · $language';
    }
    if (label.isNotEmpty) return label;
    if (language.isNotEmpty && language != 'und') return language.toUpperCase();
    return 'Audio track';
  }

  String get _selectedAudioLanguage {
    final selected = _hlsAudioTracks.where((track) => track.isSelected).firstOrNull;
    if (selected == null) return 'Audio';
    final language = selected.language?.trim() ?? '';
    final label = selected.label?.trim() ?? '';
    if (label.isNotEmpty) return label;
    if (language.isNotEmpty && language != 'und') return language.toUpperCase();
    return 'Audio';
  }

  Future<void> _showHlsAudioPicker() async {
    final player = controller;
    if (player == null || !player.isAudioTrackSupportAvailable() || _hlsAudioTracks.isEmpty) return;

    final selected = await showModalBottomSheet<VideoAudioTrack>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      builder: (context) {
        final maxHeight = MediaQuery.of(context).size.height * .78;
        return SafeArea(
          child: SizedBox(
            height: maxHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Audio language',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: _hlsAudioTracks.length,
                      physics: const AlwaysScrollableScrollPhysics(),
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: Color(0xFF292D38)),
                      itemBuilder: (context, index) {
                        final track = _hlsAudioTracks[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            track.isSelected
                                ? Icons.check_circle_rounded
                                : Icons.headphones_rounded,
                            color: track.isSelected ? lime : muted,
                          ),
                          title: Text(
                            _audioTrackName(track),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: track.codec == null
                              ? null
                              : Text(track.codec!, style: const TextStyle(color: muted)),
                          trailing: track.isSelected
                              ? const Text(
                                  'Playing',
                                  style: TextStyle(color: lime, fontWeight: FontWeight.w700),
                                )
                              : null,
                          onTap: () => Navigator.pop(context, track),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selected == null || !mounted || controller != player) return;
    try {
      await player.selectAudioTrack(selected.id);
      await _refreshHlsTracks(player);
    } catch (error) {
      if (mounted) {
        setState(() => errorMessage =
            'Could not switch audio: ${error.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  Future<void> _showHlsQualityPicker() async {
    final player = controller;
    if (player == null || !player.isVideoTrackSupportAvailable() || _hlsVideoTracks.isEmpty) return;
    final selected = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      builder: (context) {
        final maxHeight = MediaQuery.of(context).size.height * .78;
        return SafeArea(
          child: SizedBox(
            height: maxHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Video quality',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: _hlsVideoTracks.length + 1,
                      physics: const AlwaysScrollableScrollPhysics(),
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: Color(0xFF292D38)),
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.auto_awesome_rounded, color: lime),
                            title: const Text('Auto', style: TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: const Text('Let the native player adapt to network conditions'),
                            onTap: () => Navigator.pop(context, '__auto__'),
                          );
                        }
                        final track = _hlsVideoTracks[index - 1];
                        final label = track.label?.trim().isNotEmpty == true
                            ? track.label!.trim()
                            : (track.height != null ? '${track.height}p' : 'Video rendition');
                        final detail = [
                          if (track.width != null && track.height != null)
                            '${track.width}×${track.height}',
                          if (track.bitrate != null && track.bitrate! > 0)
                            '${(track.bitrate! / 1000).round()} kbps',
                        ].join(' · ');
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            track.isSelected ? Icons.check_circle_rounded : Icons.hd_rounded,
                            color: track.isSelected ? lime : muted,
                          ),
                          title: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: detail.isEmpty
                              ? null
                              : Text(detail, style: const TextStyle(color: muted)),
                          trailing: track.isSelected
                              ? const Text('Playing',
                                  style: TextStyle(color: lime, fontWeight: FontWeight.w700))
                              : null,
                          onTap: () => Navigator.pop(context, track),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selected == null || !mounted || controller != player) return;
    try {
      if (selected == '__auto__') {
        await player.selectVideoTrack(null);
      } else if (selected is VideoTrack) {
        await player.selectVideoTrack(selected);
      }
      await _refreshHlsTracks(player);
    } catch (error) {
      if (mounted) setState(() => errorMessage =
          'Could not switch quality: ${error.toString().replaceFirst('Exception: ', '')}');
    }
  }

  Future<void> _showQualityPicker() async {
    final current = active;
    final qualities = _activeAbyssQualities;
    if (current == null || !current.isAbyss || qualities.length < 2) return;

    final selected = await showModalBottomSheet<StreamChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      builder: (context) {
        final maxHeight = MediaQuery.of(context).size.height * .78;
        return SafeArea(
          child: SizedBox(
            height: maxHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Video quality',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  const Text('Switch quality without leaving the AniSteam player.',
                      style: TextStyle(color: muted)),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.separated(
                      itemCount: qualities.length,
                      physics: const AlwaysScrollableScrollPhysics(),
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: Color(0xFF292D38)),
                      itemBuilder: (context, index) {
                        final choice = qualities[index];
                        final source = choice.abyssSource!;
                        final selectedNow = choice.cacheKey == current.cacheKey;
                        final sizeMb = source.size / (1024 * 1024);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            selectedNow
                                ? Icons.check_circle_rounded
                                : Icons.high_quality_rounded,
                            color: selectedNow ? lime : muted,
                          ),
                          title: Text(source.displayLabel,
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('${sizeMb.toStringAsFixed(0)} MB'),
                          trailing: selectedNow
                              ? const Text('Playing',
                                  style: TextStyle(color: lime, fontWeight: FontWeight.w700))
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: selectedNow ? null : () => Navigator.pop(context, choice),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (selected == null || !mounted || selected.cacheKey == current.cacheKey) return;
    await _switchAbyssQuality(selected);
  }

  Future<void> _switchAbyssQuality(StreamChoice choice) async {
    final current = active;
    final oldPlayer = controller;
    if (current == null || !current.isAbyss || !choice.isAbyss ||
        current.url != choice.url || oldPlayer == null || !oldPlayer.value.isInitialized ||
        choice.cacheKey == current.cacheKey || loadingPlayer) {
      return;
    }

    // Prepare the new quality beside the current player. Do not dispose or
    // change the selected server until the new stream has initialized.
    final resumeAt = oldPlayer.value.position;
    final wasPlaying = oldPlayer.value.isPlaying;
    final nextSource = choice.abyssSource!;
    AbyssLocalProxy? nextProxy;
    VideoPlayerController? nextPlayer;
    if (mounted) {
      setState(() {
        loadingPlayer = true;
        errorMessage = null;
        showControls = true;
      });
    }

    try {
      nextProxy = await AbyssLocalProxy.start(nextSource)
          .timeout(const Duration(seconds: 40));
      nextPlayer = VideoPlayerController.networkUrl(
        nextProxy.uri,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
      );
      await nextPlayer.initialize().timeout(const Duration(seconds: 40));
      if (!mounted || controller != oldPlayer) {
        await nextPlayer.dispose();
        await nextProxy.close();
        return;
      }

      final target = resumeAt < nextPlayer.value.duration
          ? resumeAt
          : nextPlayer.value.duration;
      if (target > Duration.zero) await nextPlayer.seekTo(target);
      await nextPlayer.setPlaybackSpeed(speed);
      nextPlayer.addListener(_onVideoTick);

      final oldProxy = _abyssProxy;
      controller = nextPlayer;
      _abyssProxy = nextProxy;
      setState(() {
        active = choice;
        loadingPlayer = false;
        errorMessage = null;
        position = target;
        duration = nextPlayer!.value.duration;
        showControls = true;
      });

      if (wasPlaying) await nextPlayer.play();
      await _saveLastServer(currentEpisode ?? widget.episode, choice);
      oldPlayer.removeListener(_onVideoTick);
      await oldPlayer.dispose();
      if (oldProxy != null) await oldProxy.close();
      _scheduleHide();
    } catch (error) {
      if (nextPlayer != null) {
        try {
          nextPlayer.removeListener(_onVideoTick);
          await nextPlayer.dispose();
        } catch (_) {}
      }
      if (nextProxy != null) {
        try { await nextProxy.close(); } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        loadingPlayer = false;
        // Keep the previous quality selected and playing on failure.
        active = current;
        errorMessage = 'Could not switch to ${nextSource.displayLabel}: '
            '${error.toString().replaceFirst('Exception: ', '').replaceFirst('HttpException: ', '')}';
        showControls = true;
      });
    }
  }

  Future<void> _showServerPicker() async {
    final visibleServers = _filteredStreams;
    final selected = await showModalBottomSheet<StreamChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              const Expanded(child: Text('Playback servers', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            const Text('Direct streams use the native video player. Short links and embed pages open inside AniSteam’s WebView.',
                style: TextStyle(color: muted)),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: visibleServers.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF292D38)),
                itemBuilder: (context, index) {
                  final item = visibleServers[index];
                  return FadeSlideIn(
                    delay: Motion.stagger(index, step: 30),
                    duration: const Duration(milliseconds: 380),
                    offset: const Offset(0, 12),
                    child: ListTile(
                      leading: Icon(item.isDirect ? Icons.play_circle_fill_rounded : Icons.language_rounded,
                          color: item.url == active?.url ? lime : muted, size: 29),
                      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${Uri.tryParse(item.url)?.host ?? 'Unknown host'} · ${item.playbackKind} · ${item.language}${item.isAbyss ? ' · Multiple qualities' : ''}'),
                      trailing: item.url == active?.url
                          ? const Icon(Icons.check_circle_rounded, color: lime)
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.pop(context, item),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, const StreamChoice(title: '__refresh__', url: 'https://invalid.local')),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh servers'),
              ),
            ),
          ]),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected.title == '__refresh__') {
      await _refreshServers();
    } else {
      await _selectStream(selected, userInitiated: true);
    }
  }

  Future<void> _showEpisodes() async {
    if (!_hasPlaylist) return;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF10131A),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 18),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              const Expanded(child: Text('Episodes', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.playlist.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF292D38)),
                itemBuilder: (context, index) {
                  final episode = widget.playlist[index];
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: index == currentIndex ? lime.withValues(alpha: .15) : const Color(0xFF252936),
                      child: Text((index + 1).toString(),
                          style: TextStyle(color: index == currentIndex ? lime : Colors.white)),
                    ),
                    title: Text(episode.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(episode.source),
                    trailing: index == currentIndex ? const Icon(Icons.equalizer_rounded, color: lime) : null,
                    onTap: () => Navigator.pop(context, index),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
    if (selected != null && mounted && selected != currentIndex) await _playEpisode(selected);
  }

  bool _isCapturableMediaUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !{'https', 'http'}.contains(uri.scheme) || uri.host.isEmpty) return false;
    final path = uri.path.toLowerCase();
    final lower = raw.toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.mp4') ||
        path.endsWith('.m4v') || path.endsWith('.webm') ||
        lower.contains('.m3u8?') || lower.contains('.mp4?') ||
        lower.contains('.m4v?') || lower.contains('.webm?');
  }

  Future<void> _captureWebMedia(String rawUrl, StreamChoice embedChoice) async {
    final url = rawUrl.trim();
    if (!mounted || active?.url != embedChoice.url ||
        active?.isDirect == true || _nativeHandoffInProgress ||
        !_isCapturableMediaUrl(url) || !_capturedMediaUrls.add(url)) return;

    final hls = AniApi.isHlsUrl(url);
    final captured = StreamChoice(
      title: '${embedChoice.title} · Native ${hls ? 'HLS' : 'MP4'}',
      url: url,
      source: 'WebView capture',
      type: hls ? 'hls' : 'direct',
      language: embedChoice.language,
    );
    _nativeHandoffInProgress = true;
    _capturedFromEmbed = embedChoice;
    if (mounted) {
      setState(() {
        streams = [
          ...streams.where((item) => item.url != url),
          captured,
          embedChoice,
        ];
      });
    }
    await _selectStream(captured, userInitiated: false);
    if (mounted) _nativeHandoffInProgress = false;
  }

  Widget _playerSurface({required bool isFullscreen}) {
    final choice = active;
    if (choice == null) {
      return const ColoredBox(color: Colors.black, child: Center(child: LogoLoader(size: 44)));
    }
    if (choice.isDirect) {
      final c = controller;
      if (c == null || !c.value.isInitialized) {
        return const ColoredBox(color: Colors.black);
      }
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: FittedBox(
            // Never crop the encoded frame in fullscreen; preserve the full image.
            fit: BoxFit.contain,
            child: SizedBox(
              width: c.value.size.width,
              height: c.value.size.height,
              child: VideoPlayer(c),
            ),
          ),
        ),
      );
    }

    final host = Uri.tryParse(choice.url)?.host.toLowerCase() ?? '';
    // Detect AbyssPlayer links by their domain, including subdomains such
    // as player.abyssplayer.com. Keep the actual server URL in the iframe.
    final useAbyssIframe = host == 'abyssplayer.com' ||
        host.endsWith('.abyssplayer.com') ||
        host == 'abyss.to' ||
        host.endsWith('.abyss.to');
    final escapedSrc = choice.url
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    final abyssIframeHtml = '<!doctype html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">'
        '<meta charset="utf-8">'
        '<style>html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden}'
        'iframe{border:0;width:100%;height:100%;display:block;background:#000}</style>'
        '</head><body><iframe width="640" height="360" src="$escapedSrc" '
        'allow="autoplay; fullscreen; picture-in-picture; encrypted-media" '
        'allowfullscreen frameborder="0" scrolling="0"></iframe></body></html>';

    return InAppWebView(
      key: _webViewKey,
      // Abyss player URLs are loaded through the embedded iframe wrapper.
      // Other providers continue loading their own URLs directly.
      initialData: useAbyssIframe
          ? InAppWebViewInitialData(
              data: abyssIframeHtml,
              baseUrl: WebUri(Uri.tryParse(choice.url)?.origin ?? 'https://abyss.to'),
            )
          : null,
      initialUrlRequest: useAbyssIframe ? null : URLRequest(url: WebUri(choice.url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        iframeAllowFullscreen: true,
        isElementFullscreenEnabled: true,
        allowsInlineMediaPlayback: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        allowFileAccess: false,
        allowContentAccess: true,
        supportMultipleWindows: false,
        javaScriptCanOpenWindowsAutomatically: false,
        userAgent:
            'Mozilla/5.0 (Linux; Android 13; Pixel 7 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      ),
      onWebViewCreated: (web) => webController = web,
      onLoadResource: (web, resource) {
        final resourceUrl = resource.url?.toString() ?? '';
        if (resourceUrl.isNotEmpty) {
          unawaited(_captureWebMedia(resourceUrl, choice));
        }
      },
      onLoadStart: (web, url) {
        if (mounted) setState(() => webLoading = true);
      },
      onLoadStop: (web, url) {
        if (mounted) setState(() => webLoading = false);
        if (!useAbyssIframe && active?.url == choice.url) {
          unawaited(_saveLastServer(currentEpisode ?? widget.episode, choice));
        }
      },
      shouldOverrideUrlLoading: (web, action) async {
        final uri = action.request.url;
        if (uri == null) return NavigationActionPolicy.CANCEL;
        final scheme = uri.scheme.toLowerCase();

        // Never allow an Abyss player click to launch another Android app,
        // browser intent, market page, or custom URL scheme.
        if (scheme != 'https' && scheme != 'http') {
          return NavigationActionPolicy.CANCEL;
        }

        if (useAbyssIframe && action.isForMainFrame == true) {
          // Simple redirect blocker: keep top-level redirects inside the
          // local wrapper, while allowing the player iframe to reach its CDN.
          return NavigationActionPolicy.CANCEL;
        }
        return NavigationActionPolicy.ALLOW;
      },
      onCreateWindow: (web, action) async {
        // Pop-up windows are a common source of redirect loops on short-link
        // pages. Do not create a second WebView/window; keep navigation in
        // the existing player only.
        return false;
      },
      onReceivedError: (web, request, error) {
        if (request.isForMainFrame == true && mounted) {
          setState(() {
            webLoading = false;
            errorMessage = 'This embedded server failed. Choose another server manually using the server button.';
          });
          unawaited(_handleCurrentServerFailure());
        }
      },
      onEnterFullscreen: (web) async {
        if (!mounted || webFullscreen) return;
        setState(() => webFullscreen = true);
        await SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      },
      onExitFullscreen: (web) async {
        if (!mounted || !webFullscreen) return;
        setState(() => webFullscreen = false);
        await SystemChrome.setPreferredOrientations([]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
    );
  }

  Widget _seekFlashOverlay() => Positioned.fill(
        child: IgnorePointer(
          child: Row(children: [
            Expanded(child: _SeekBadge(visible: seekFlash == -1, icon: Icons.fast_rewind_rounded)),
            Expanded(child: _SeekBadge(visible: seekFlash == 1, icon: Icons.fast_forward_rounded)),
          ]),
        ),
      );

  Widget _directControls({required bool isFullscreen}) {
    final c = controller;
    final value = c?.value;
    final playing = value?.isPlaying == true;
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final currentMs = position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !showControls || locked,
        child: AnimatedOpacity(
          opacity: showControls && !locked ? 1 : 0,
          duration: Motion.fast,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB8000000), Colors.transparent, Colors.transparent, Color(0xDD000000)],
                stops: [0, .25, .62, 1],
              ),
            ),
            child: Stack(children: [
              Positioned(
                left: 6,
                right: 6,
                top: 0,
                child: AnimatedSlide(
                  offset: showControls ? Offset.zero : const Offset(0, -.5),
                  duration: Motion.base,
                  curve: Motion.emphasized,
                  child: Row(children: [
                    IconButton(
                      onPressed: () {
                        if (isFullscreen) {
                          _leaveFullscreen();
                        } else {
                          Navigator.maybePop(context);
                        }
                      },
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                    ),
                    Expanded(
                      child: Text('$_animeTitle · ${currentEpisode?.title ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                    ),
                    IconButton(onPressed: _showServerPicker, icon: const Icon(Icons.dns_rounded, color: Colors.white)),
                    IconButton(onPressed: _openExternal, icon: const Icon(Icons.open_in_new_rounded, color: Colors.white)),
                  ]),
                ),
              ),
              Center(
                child: AnimatedScale(
                  scale: showControls ? 1 : .85,
                  duration: Motion.base,
                  curve: Curves.easeOutBack,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton(
                      onPressed: _hasPrevious ? () => _playEpisode(currentIndex - 1) : null,
                      iconSize: 36,
                      icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                    ),
                    const SizedBox(width: 18),
                    IconButton.filled(
                      onPressed: _togglePlayPause,
                      iconSize: 36,
                      style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .18)),
                      icon: AnimatedSwitcher(
                        duration: Motion.fast,
                        transitionBuilder: (child, a) =>
                            ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: child)),
                        child: Icon(
                          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          key: ValueKey(playing),
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    IconButton(
                      onPressed: _hasNext ? () => _playEpisode(currentIndex + 1) : null,
                      iconSize: 36,
                      icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                    ),
                  ]),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 8,
                child: AnimatedSlide(
                  offset: showControls ? Offset.zero : const Offset(0, .5),
                  duration: Motion.base,
                  curve: Motion.emphasized,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (duration > Duration.zero)
                      Slider(
                        value: currentMs,
                        min: 0,
                        max: maxMs,
                        onChanged: (ms) => setState(() => position = Duration(milliseconds: ms.round())),
                        onChangeEnd: (ms) => controller?.seekTo(Duration(milliseconds: ms.round())),
                        activeColor: lime,
                        inactiveColor: Colors.white24,
                      ),
                    Row(children: [
                      Text('${_durationText(position)} / ${_durationText(duration)}',
                          style: const TextStyle(color: Colors.white, fontSize: 11)),
                      const Spacer(),
                      if (active?.isHls == true && _hlsAudioTracks.isNotEmpty)
                        TextButton.icon(
                          onPressed: _showHlsAudioPicker,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            minimumSize: const Size(0, 36),
                          ),
                          icon: const Icon(Icons.audiotrack_rounded, size: 18),
                          label: Text(
                            _selectedAudioLanguage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                        ),
                      if (active?.isHls == true && _hlsVideoTracks.length > 1)
                        PopupMenuButton<String>(
                          tooltip: 'Video quality',
                          icon: const Icon(Icons.tune_rounded, color: Colors.white),
                          color: const Color(0xFF10131A),
                          onSelected: (_) => unawaited(_showHlsQualityPicker()),
                          itemBuilder: (context) => const [
                            PopupMenuItem(value: 'quality', child: Text('Video quality')),
                          ],
                        ),
                      if (active?.isAbyss == true && _activeAbyssQualities.length > 1)
                        TextButton.icon(
                          onPressed: loadingPlayer ? null : _showQualityPicker,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: const Size(0, 36),
                          ),
                          icon: const Icon(Icons.hd_rounded, size: 18),
                          label: Text(
                            active!.abyssSource!.displayLabel,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                        ),
                      Text('$speed×', style: const TextStyle(color: Colors.white, fontSize: 12)),
                      IconButton(onPressed: _showSpeedPicker, icon: const Icon(Icons.speed_rounded, color: Colors.white)),
                      IconButton(                        onPressed: () => setState(() {
                          locked = true;
                          showControls = false;
                        }),
                        icon: const Icon(Icons.lock_outline_rounded, color: Colors.white),
                      ),
                      IconButton(
                        onPressed: _toggleFullscreen,
                        icon: Icon(isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  String _durationText(Duration value) {
    final seconds = value.inSeconds;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainder = seconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = remainder.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  Widget _playerArea({required bool isFullscreen}) {
    final player = _playerSurface(isFullscreen: isFullscreen);
    final direct = active?.isDirect == true;
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        player,
        if (direct) _seekFlashOverlay(),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: loadingPlayer
                  ? const ColoredBox(
                      key: ValueKey('player-loading'),
                      color: Color(0x66000000),
                      child: Center(child: LogoLoader(size: 44)),
                    )
                  : webLoading
                      ? const ColoredBox(
                          key: ValueKey('web-loading'),
                          color: Color(0x66000000),
                          child: Center(child: LogoLoader(size: 44)),
                        )
                      : (direct && controller?.value.isBuffering == true)
                          ? Center(
                              key: const ValueKey('player-buffering'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xD9101218),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: Colors.white.withValues(alpha: .12)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 23,
                                      height: 23,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: lime,
                                      ),
                                    ),
                                    SizedBox(width: 12),
                                    Text('Buffering…', style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                    )),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink(key: ValueKey('player-ready')),
            ),
          ),
        ),
        if (direct) _directControls(isFullscreen: isFullscreen),
        if (direct && isFullscreen && _hasNext && showControls && !locked)
          Positioned(
            right: 18,
            bottom: 88,
            child: Material(
              color: const Color(0xE9100D1B),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: loadingPlayer ? null : () => _playEpisode(currentIndex + 1),
                child: Container(
                  width: 218,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: lime.withValues(alpha: .42)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 48,
                        decoration: BoxDecoration(
                          color: lime.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.play_circle_fill_rounded, color: lime, size: 27),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'UP NEXT',
                              style: TextStyle(
                                color: lime,
                                fontSize: 9,
                                letterSpacing: 1.2,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.playlist[currentIndex + 1].title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (!direct && isFullscreen && showControls && !locked)
          Positioned(
            left: 6,
            right: 6,
            top: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xCC000000), Colors.transparent],
                ),
              ),
              child: Row(children: [
                IconButton(onPressed: _leaveFullscreen, icon: const Icon(Icons.arrow_back_rounded, color: Colors.white)),
                Expanded(
                  child: Text(currentEpisode?.title ?? 'AniSteam Player',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                ),
                IconButton(onPressed: _showServerPicker, icon: const Icon(Icons.dns_rounded, color: Colors.white)),
                IconButton(onPressed: _openExternal, icon: const Icon(Icons.open_in_new_rounded, color: Colors.white)),
                IconButton(onPressed: _toggleFullscreen, icon: const Icon(Icons.fullscreen_exit_rounded, color: Colors.white)),
              ]),
            ),
          ),
        if (locked)
          Positioned(
            right: 14,
            bottom: 14,
            child: FilledButton.tonalIcon(
              onPressed: () => setState(() {
                locked = false;
                showControls = true;
                _scheduleHide();
              }),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Unlock controls'),
            ),
          ),
      ],
    );
    if (!direct) return stack;
    // One gesture layer for tap-to-toggle and double-tap seek. Translucent so
    // the control buttons on top keep their own taps (also fixes: tapping the
    // video while controls were visible used to do nothing).
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _toggleControls,
        onDoubleTapDown: (d) =>
            _doubleTapFraction = box.maxWidth <= 0 ? .5 : d.localPosition.dx / box.maxWidth,
        onDoubleTap: _onDoubleTapSeek,
        child: stack,
      ),
    );
  }

  Widget _fullscreenScaffold() => Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(child: _playerArea(isFullscreen: true)),
      );

  Widget _normalScaffold() => Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: const Row(children: [
            AniSteamLogo(size: 30),
            SizedBox(width: 8),
            Text('AniSteam Player', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
          ]),
          actions: [
            IconButton(tooltip: 'Reload player', onPressed: _reloadPlayback, icon: const Icon(Icons.refresh_rounded)),
            IconButton(tooltip: 'Choose server', onPressed: streams.isEmpty ? null : _showServerPicker, icon: const Icon(Icons.dns_rounded)),
            IconButton(tooltip: 'Fullscreen', onPressed: active == null ? null : _toggleFullscreen, icon: const Icon(Icons.fullscreen_rounded)),
          ],
        ),
        body: loadingStreams
            ? const Center(child: LogoLoader(size: 58))
            : errorMessage != null && active == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: FadeSlideIn(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Floating(child: Icon(Icons.cloud_off_rounded, color: warm, size: 44)),
                          const SizedBox(height: 12),
                          const Text('Playback unavailable', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 8),
                          Text(errorMessage!, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _refreshServers,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Retry servers'),
                          ),
                        ]),
                      ),
                    ),
                  )
                : ListView(
                    physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                    children: [
                      AspectRatio(aspectRatio: 16 / 9, child: _playerArea(isFullscreen: false)),
                      AnimatedSize(
                        duration: Motion.base,
                        curve: Motion.emphasized,
                        alignment: Alignment.topCenter,
                        child: errorMessage != null
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(13),
                                  decoration: BoxDecoration(
                                    color: warm.withValues(alpha: .08),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: warm.withValues(alpha: .28)),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        const Icon(Icons.warning_amber_rounded, color: warm, size: 19),
                                        const SizedBox(width: 8),
                                        const Expanded(child: Text('Playback issue', style: TextStyle(fontWeight: FontWeight.w800))),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: 'Retry playback',
                                          onPressed: loadingPlayer ? null : _reloadPlayback,
                                          icon: const Icon(Icons.refresh_rounded),
                                        ),
                                      ]),
                                      Text(errorMessage!, style: const TextStyle(color: warm, height: 1.4)),
                                      if (streams.isNotEmpty)
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton.icon(
                                            onPressed: _showServerPicker,
                                            icon: const Icon(Icons.dns_rounded, size: 17),
                                            label: const Text('Choose server'),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              )
                            : const SizedBox(width: double.infinity),
                      ),
                      FadeSlideIn(
                        delay: const Duration(milliseconds: 120),
                        child: _infoSection(),
                      ),
                    ],
                  ),
      );

  Widget _infoSection() {
    final subtitle = '${currentEpisode?.title ?? 'Playing episode'} · ${active?.title ?? 'Finding server'}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_animeTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 5),
        AnimatedSwitcher(
          duration: Motion.base,
          child: Text(subtitle, key: ValueKey(subtitle), style: const TextStyle(color: muted)),
        ),
        if (_activeAbyssQualities.length > 1) ...[
          const SizedBox(height: 12),
          Row(children: [
            const Text('QUALITY', style: TextStyle(
              color: muted, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.1,
            )),
            const SizedBox(width: 10),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _activeAbyssQualities.map((choice) {
                    final selected = choice.cacheKey == active?.cacheKey;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(choice.abyssSource!.displayLabel),
                        selected: selected,
                        onSelected: selected || loadingPlayer
                            ? null
                            : (_) => _switchAbyssQuality(choice),
                        selectedColor: lime.withValues(alpha: .22),
                        side: BorderSide(color: selected ? lime : const Color(0xFF353A46)),
                        labelStyle: TextStyle(
                          color: selected ? lime : Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                        showCheckmark: false,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ]),
        ],
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('PLAYBACK SERVERS',
                  style: TextStyle(color: muted, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              const SizedBox(height: 3),
              Text('${_filteredStreams.length} available · choose one to play',
                  style: const TextStyle(color: muted, fontSize: 11)),
            ]),
          ),
          PopupMenuButton<String>(
            tooltip: 'Sort servers',
            initialValue: serverSort,
            onSelected: (value) => setState(() => serverSort = value),
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'recommended', child: Text('Recommended order')),
              PopupMenuItem(value: 'name', child: Text('Name (A–Z)')),
              PopupMenuItem(value: 'direct', child: Text('Direct streams first')),
              PopupMenuItem(value: 'embedded', child: Text('Embedded players first')),
            ],
            icon: const Icon(Icons.sort_rounded),
          ),
          TextButton.icon(
            onPressed: _refreshServers,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Refresh'),
          ),
        ]),
        if (streams.isEmpty)
          const Text('No servers returned for this episode.', style: TextStyle(color: muted))
        else ...[
          TextField(
            key: const ValueKey('server-filter'),
            controller: serverFilterController,
            onChanged: (value) => setState(() => serverFilter = value),
            decoration: InputDecoration(
              hintText: 'Search servers by name or host',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: serverFilter.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear server filter',
                      onPressed: () {
                        serverFilterController.clear();
                        setState(() => serverFilter = '');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          const SizedBox(height: 8),
          Builder(builder: (context) {
            final visibleServers = _filteredStreams;
            if (visibleServers.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  serverFilter.isNotEmpty
                      ? 'No matching servers. Clear the search or try another name.'
                      : 'No servers were returned by the provider.',
                  style: const TextStyle(color: muted, height: 1.4),
                ),
              );
            }
            return Column(
              children: visibleServers.map((choice) {
                final selected = choice.url == active?.url;
                final host = Uri.tryParse(choice.url)?.host ?? 'Unknown host';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: selected ? lime.withValues(alpha: .09) : surface,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: selected || loadingPlayer || webLoading
                          ? null
                          : () => _selectStream(choice, userInitiated: true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: selected ? lime.withValues(alpha: .65) : Colors.white.withValues(alpha: .08),
                          ),
                        ),
                        child: Row(children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: selected ? lime.withValues(alpha: .16) : Colors.white.withValues(alpha: .06),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              choice.isDirect ? Icons.play_circle_outline_rounded : Icons.language_rounded,
                              color: selected ? lime : muted,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(choice.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w800)),
                                const SizedBox(height: 3),
                                Text('$host · ${choice.playbackKind}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: muted, fontSize: 11)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (selected)
                            const Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.graphic_eq_rounded, color: lime, size: 17),
                              SizedBox(width: 4),
                              Text('Active', style: TextStyle(color: lime, fontSize: 11, fontWeight: FontWeight.w800)),
                            ])
                          else
                            const Icon(Icons.chevron_right_rounded, color: muted),
                        ]),
                      ),
                    ),
                  ),
                );
              }).toList(),
            );
          }),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(currentEpisode?.title ?? 'Episode', style: const TextStyle(fontWeight: FontWeight.w900)),
              const SizedBox(height: 5),
              Text(active?.playbackKind ?? 'Resolving playback server', style: const TextStyle(color: muted)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _hasPrevious ? () => _playEpisode(currentIndex - 1) : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12)),
                    label: const Text('Prev', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _hasPlaylist ? _showEpisodes : null,
                    icon: const Icon(Icons.playlist_play_rounded),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12)),
                    label: const Text('List', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _hasNext ? () => _playEpisode(currentIndex + 1) : null,
                    icon: const Icon(Icons.skip_next_rounded),
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12)),
                    label: const Text('Next', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ]),
            ]),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(
            'Short links and embedded player pages stay inside AniSteam. Direct MP4/HLS streams use the in-app video player (double-tap the left or right side to jump 10 seconds); use Open external player to hand a link to another Android app.',
            style: TextStyle(color: muted, height: 1.45),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    // PopScope replaces the deprecated WillPopScope (and also handles
    // Android predictive back + embedded-page fullscreen).
    return PopScope(
      canPop: !fullscreen && !webFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (fullscreen) {
          unawaited(_leaveFullscreen());
        } else if (webFullscreen) {
          unawaited(_exitWebFullscreen());
        }
      },
      child: fullscreen ? _fullscreenScaffold() : _normalScaffold(),
    );
  }
}

class _SeekBadge extends StatelessWidget {
  const _SeekBadge({required this.visible, required this.icon});
  final bool visible;
  final IconData icon;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.fast,
        child: AnimatedScale(
          scale: visible ? 1 : .7,
          duration: Motion.base,
          curve: Curves.easeOutBack,
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, color: Colors.white, size: 30),
                const Text('10s', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
        ),
      );
}