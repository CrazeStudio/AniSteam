import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/player_controls.dart';
import '../widgets/player_side_sheet.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.anime, required this.episodes, required this.initialIndex, required this.serverRepository, required this.library});
  final AnimeItem anime;
  final List<EpisodeItem> episodes;
  final int initialIndex;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late int _episodeIndex;
  VideoPlayerController? _controller;
  Timer? _hideTimer;
  Timer? _progressTimer;
  bool _loading = true;
  bool _showControls = true;
  bool _showSideSheet = false;
  bool _isFullscreen = false;
  String? _error;
  List<ServerEntry> _servers = const [];
  ServerEntry? _selectedServer;
  List<PlaybackSource> _sources = const [];
  PlaybackSource? _selectedSource;

  @override
  void initState() {
    super.initState();
    _episodeIndex = widget.initialIndex.clamp(0, widget.episodes.length - 1);
    if (widget.library.keepScreenAwake) WakelockPlus.enable();
    _loadEpisode();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _progressTimer?.cancel();
    _saveProgressSnapshot();
    _controller?.dispose();
    WakelockPlus.disable();
    _exitFullscreenSystemUi();
    super.dispose();
  }

  Future<void> _loadEpisode() async {
    final ep = widget.episodes[_episodeIndex];
    setState(() { _loading = true; _error = null; _servers = const []; _sources = const []; _selectedServer = null; _selectedSource = null; });
    try {
      final servers = await widget.serverRepository.getServers(provider: widget.anime.provider, episodeId: ep.id);
      if (!mounted) return;
      setState(() => _servers = servers);
      if (servers.isEmpty) {
        setState(() { _loading = false; _error = 'No playable servers found for this episode.'; });
        return;
      }
      await _selectServer(servers.first);
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _selectServer(ServerEntry server) async {
    final ep = widget.episodes[_episodeIndex];
    setState(() { _selectedServer = server; _loading = true; _error = null; });
    try {
      final sources = await widget.serverRepository.resolveSources(provider: widget.anime.provider, episodeId: ep.id, server: server);
      if (!mounted) return;
      setState(() => _sources = sources);
      if (sources.isEmpty) {
        setState(() { _loading = false; _error = 'No streams returned by ${server.name}. Try another server.'; });
        return;
      }
      await _playSource(sources.first);
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _playSource(PlaybackSource source) async {
    final previousPosition = _controller?.value.position;
    await _controller?.dispose();
    _progressTimer?.cancel();
    final controller = VideoPlayerController.networkUrl(Uri.parse(source.url), httpHeaders: source.headers);
    setState(() { _selectedSource = source; _controller = controller; _loading = true; _error = null; });
    try {
      await controller.initialize();
      if (!mounted) { await controller.dispose(); return; }
      if (previousPosition != null && previousPosition > Duration.zero) {
        await controller.seekTo(previousPosition);
      } else {
        final saved = widget.library.progressFor(widget.anime.id);
        if (saved != null && saved.episodeId == widget.episodes[_episodeIndex].id && saved.positionSeconds > 5) {
          await controller.seekTo(Duration(seconds: saved.positionSeconds));
        }
      }
      await controller.play();
      _scheduleHideControls();
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _saveProgressSnapshot());
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Playback failed: $e'; });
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

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_controller?.value.isPlaying ?? false) && !_showSideSheet) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleFullscreen() {
    setState(() => _isFullscreen = !_isFullscreen);
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    } else {
      _exitFullscreenSystemUi();
    }
  }

  void _exitFullscreenSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  @override
  Widget build(BuildContext context) {
    final ep = widget.episodes[_episodeIndex];
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () { setState(() => _showControls = !_showControls); if (_showControls) _scheduleHideControls(); },
            child: Center(
              child: controller != null && controller.value.isInitialized
                  ? AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller))
                  : const SizedBox.shrink(),
            ),
          ),
          if (_loading) const Center(child: CircularProgressIndicator(color: AppTheme.accent)),
          if (_error != null && !_loading)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.error_outline_rounded, color: AppTheme.danger, size: 42),
                  const SizedBox(height: 10),
                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _loadEpisode, child: const Text('Retry')),
                ]),
              ),
            ),
          if (_showControls && controller != null && controller.value.isInitialized)
            PlayerControls(
              controller: controller,
              title: widget.anime.title,
              subtitle: ep.displayTitle,
              isFullscreen: _isFullscreen,
              hasNextEpisode: _episodeIndex < widget.episodes.length - 1,
              onBack: () => Navigator.of(context).pop(),
              onTogglePlay: () {
                if (controller.value.isPlaying) { controller.pause(); } else { controller.play(); _scheduleHideControls(); }
                setState(() {});
              },
              onSeekRelative: (delta) {
                final target = controller.value.position + delta;
                controller.seekTo(target < Duration.zero ? Duration.zero : target);
                _scheduleHideControls();
              },
              onToggleFullscreen: _toggleFullscreen,
              onOpenSideSheet: () => setState(() => _showSideSheet = true),
              onNextEpisode: () { _episodeIndex++; _loadEpisode(); },
            ),
          if (_showSideSheet)
            Align(
              alignment: Alignment.centerRight,
              child: PlayerSideSheet(
                episodes: widget.episodes,
                currentEpisodeIndex: _episodeIndex,
                servers: _servers,
                selectedServer: _selectedServer,
                sources: _sources,
                selectedSource: _selectedSource,
                onEpisodeSelected: (idx) { setState(() { _showSideSheet = false; _episodeIndex = idx; }); _loadEpisode(); },
                onServerSelected: (s) { setState(() => _showSideSheet = false); _selectServer(s); },
                onSourceSelected: (src) { setState(() => _showSideSheet = false); _playSource(src); },
                onClose: () => setState(() => _showSideSheet = false),
              ),
            ),
        ],
      ),
    );
  }
}
