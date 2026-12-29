import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../theme/app_theme.dart';

class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.controller,
    required this.title,
    required this.subtitle,
    required this.isFullscreen,
    required this.hasNextEpisode,
    required this.onBack,
    required this.onTogglePlay,
    required this.onSeekRelative,
    required this.onToggleFullscreen,
    required this.onOpenSideSheet,
    required this.onNextEpisode,
  });

  final VideoPlayerController controller;
  final String title;
  final String subtitle;
  final bool isFullscreen;
  final bool hasNextEpisode;
  final VoidCallback onBack;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onOpenSideSheet;
  final VoidCallback onNextEpisode;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (_, value, __) {
        final duration = value.duration;
        final position = value.position;
        final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
        final posMs = position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB8000000), Color(0x33000000), Color(0xCC000000)]),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    children: [
                      IconButton(icon: const Icon(Icons.arrow_back_rounded, color: Colors.white), onPressed: onBack),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          ],
                        ),
                      ),
                      IconButton(icon: const Icon(Icons.tune_rounded, color: Colors.white), tooltip: 'Episodes, Servers & Quality', onPressed: onOpenSideSheet),
                    ],
                  ),
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(iconSize: 34, color: Colors.white, icon: const Icon(Icons.replay_10_rounded), onPressed: () => onSeekRelative(const Duration(seconds: -10))),
                    const SizedBox(width: 24),
                    Material(
                      color: AppTheme.primary.withValues(alpha: 0.9),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onTogglePlay,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 36),
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    IconButton(iconSize: 34, color: Colors.white, icon: const Icon(Icons.forward_10_rounded), onPressed: () => onSeekRelative(const Duration(seconds: 10))),
                  ],
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 10, 8),
                  child: Column(
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                          activeTrackColor: AppTheme.accent,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: AppTheme.accent,
                        ),
                        child: Slider(value: posMs, max: maxMs, onChanged: (v) => controller.seekTo(Duration(milliseconds: v.toInt()))),
                      ),
                      Row(
                        children: [
                          Text('${_format(position)} / ${_format(duration)}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                          const Spacer(),
                          if (hasNextEpisode)
                            TextButton.icon(
                              onPressed: onNextEpisode,
                              icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 18),
                              label: const Text('Next Ep', style: TextStyle(color: Colors.white, fontSize: 12)),
                            ),
                          IconButton(
                            icon: Icon(isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
                            onPressed: onToggleFullscreen,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _format(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
