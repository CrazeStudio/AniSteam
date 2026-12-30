import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../theme/app_theme.dart';

class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.controller,
    required this.title,
    required this.subtitle,
    this.serverLabel,
    required this.isFullscreen,
    required this.hasNextEpisode,
    this.playbackSpeed = 1.0,
    this.qualityLabel = 'Auto',
    this.fitLabel = 'Fit',
    this.skipSeconds = 10,
    required this.onBack,
    required this.onTogglePlay,
    required this.onSeekRelative,
    required this.onToggleFullscreen,
    required this.onOpenSideSheet,
    this.onOpenEpisodesSheet,
    this.onOpenServersSheet,
    required this.onNextEpisode,
    this.onCycleSpeed,
    this.onCycleFit,
    this.onOpenQuality,
    this.onLockControls,
  });

  final VideoPlayerController controller;
  final String title;
  final String subtitle;
  final String? serverLabel;
  final bool isFullscreen;
  final bool hasNextEpisode;
  final double playbackSpeed;
  final String qualityLabel;
  final String fitLabel;
  final int skipSeconds;
  final VoidCallback onBack;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onOpenSideSheet;
  final VoidCallback? onOpenEpisodesSheet;
  final VoidCallback? onOpenServersSheet;
  final VoidCallback onNextEpisode;
  final VoidCallback? onCycleSpeed;
  final VoidCallback? onCycleFit;
  final VoidCallback? onOpenQuality;
  final VoidCallback? onLockControls;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (_, value, __) {
        final duration = value.duration;
        final position = value.position;
        final maxMs = duration.inMilliseconds > 0
            ? duration.inMilliseconds.toDouble()
            : 1.0;
        final posMs = position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
        final bufferedMs = _maxBufferedMs(value, maxMs);
        final speedLabel = playbackSpeed == playbackSpeed.roundToDouble()
            ? '${playbackSpeed.toInt()}x'
            : '${playbackSpeed}x';

        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.0, 0.35, 0.65, 1.0],
              colors: [
                Color(0xD9000000),
                Color(0x40000000),
                Color(0x40000000),
                Color(0xE6000000),
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                // Top cinema HUD bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
                        tooltip: 'Back',
                        onPressed: onBack,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (serverLabel != null &&
                                    serverLabel!.trim().isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary
                                          .withValues(alpha: 0.22),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: AppTheme.primary
                                            .withValues(alpha: 0.5),
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Text(
                                      serverLabel!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppTheme.primarySoft,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      _HudPill(
                        label: qualityLabel,
                        icon: Icons.high_quality_rounded,
                        highlighted: qualityLabel.toLowerCase() != 'auto',
                        onTap: onOpenQuality ?? onOpenSideSheet,
                      ),
                      const SizedBox(width: 5),
                      if (onCycleSpeed != null) ...[
                        _HudPill(
                          label: speedLabel,
                          highlighted: playbackSpeed != 1.0,
                          onTap: onCycleSpeed!,
                        ),
                        const SizedBox(width: 5),
                      ],
                      if (onCycleFit != null) ...[
                        _HudPill(
                          label: fitLabel,
                          icon: Icons.aspect_ratio_rounded,
                          onTap: onCycleFit!,
                        ),
                        const SizedBox(width: 2),
                      ],
                      if (onLockControls != null)
                        IconButton(
                          icon: const Icon(
                            Icons.lock_open_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          tooltip: 'Lock Controls',
                          visualDensity: VisualDensity.compact,
                          onPressed: onLockControls,
                        ),
                      IconButton(
                        icon: const Icon(Icons.list_rounded, color: Colors.white, size: 21),
                        tooltip: 'Episodes',
                        visualDensity: VisualDensity.compact,
                        onPressed: onOpenEpisodesSheet ?? onOpenSideSheet,
                      ),
                      IconButton(
                        icon: const Icon(Icons.dns_rounded, color: Colors.white, size: 20),
                        tooltip: 'Servers',
                        visualDensity: VisualDensity.compact,
                        onPressed: onOpenServersSheet ?? onOpenSideSheet,
                      ),
                    ],
                  ),
                ),

                const Spacer(),

                // Center transport controls
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _SkipButton(
                      label: '-${skipSeconds}s',
                      icon: Icons.replay_10_rounded,
                      onTap: () => onSeekRelative(Duration(seconds: -skipSeconds)),
                    ),
                    const SizedBox(width: 28),
                    GestureDetector(
                      onTap: onTogglePlay,
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: AppTheme.primaryGradient,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.primary.withValues(alpha: 0.55),
                              blurRadius: 24,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (value.isBuffering)
                              const SizedBox(
                                width: 60,
                                height: 60,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white70,
                                ),
                              ),
                            Icon(
                              value.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 38,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 28),
                    _SkipButton(
                      label: '+${skipSeconds}s',
                      icon: Icons.forward_10_rounded,
                      onTap: () => onSeekRelative(Duration(seconds: skipSeconds)),
                    ),
                  ],
                ),

                const Spacer(),

                // Bottom scrubber & action bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 10, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _BufferedGradientScrubber(
                        positionMs: posMs,
                        bufferedMs: bufferedMs,
                        maxMs: maxMs,
                        onSeek: (ms) =>
                            controller.seekTo(Duration(milliseconds: ms.toInt())),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            _format(position),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Text(
                            '  /  ',
                            style: TextStyle(
                              color: Colors.white38,
                              fontSize: 11,
                            ),
                          ),
                          Text(
                            _format(duration),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const Spacer(),
                          if (hasNextEpisode) ...[
                            InkWell(
                              onTap: onNextEpisode,
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  gradient: AppTheme.primaryGradient,
                                  borderRadius: BorderRadius.circular(999),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppTheme.primary
                                          .withValues(alpha: 0.35),
                                      blurRadius: 10,
                                    ),
                                  ],
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.skip_next_rounded,
                                      color: Colors.white,
                                      size: 16,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Next Ep',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          IconButton(
                            icon: Icon(
                              isFullscreen
                                  ? Icons.fullscreen_exit_rounded
                                  : Icons.fullscreen_rounded,
                              color: Colors.white,
                            ),
                            tooltip:
                                isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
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

  double _maxBufferedMs(VideoPlayerValue value, double maxMs) {
    if (value.buffered.isEmpty) return 0;
    var endMs = 0;
    for (final range in value.buffered) {
      if (range.end.inMilliseconds > endMs) {
        endMs = range.end.inMilliseconds;
      }
    }
    return endMs.clamp(0, maxMs.toInt()).toDouble();
  }

  String _format(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _HudPill extends StatelessWidget {
  const _HudPill({
    required this.label,
    required this.onTap,
    this.icon,
    this.highlighted = false,
  });

  final String label;
  final IconData? icon;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted
          ? AppTheme.primary.withValues(alpha: 0.25)
          : Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: highlighted
                  ? AppTheme.primary.withValues(alpha: 0.7)
                  : Colors.white24,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13,
                  color: highlighted ? AppTheme.primarySoft : Colors.white70,
                ),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: highlighted ? Colors.white : Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.38),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24, width: 0.9),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BufferedGradientScrubber extends StatelessWidget {
  const _BufferedGradientScrubber({
    required this.positionMs,
    required this.bufferedMs,
    required this.maxMs,
    required this.onSeek,
  });

  final double positionMs;
  final double bufferedMs;
  final double maxMs;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    final safeMax = maxMs <= 0 ? 1.0 : maxMs;
    final posRatio = (positionMs / safeMax).clamp(0.0, 1.0);
    final bufRatio = (bufferedMs / safeMax).clamp(0.0, 1.0);

    return SizedBox(
      height: 28,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Track layer showing total, buffered, and gradient played progress
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: LayoutBuilder(
              builder: (_, constraints) {
                final width = constraints.maxWidth;
                return SizedBox(
                  height: 4,
                  width: width,
                  child: Stack(
                    children: [
                      // Unbuffered background track
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      // Buffered range track
                      if (bufRatio > 0)
                        FractionallySizedBox(
                          widthFactor: bufRatio,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      // Played Electric Sakura gradient track
                      if (posRatio > 0)
                        FractionallySizedBox(
                          widthFactor: posRatio,
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: AppTheme.primaryGradient,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.primary.withValues(alpha: 0.5),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          // Transparent interactive Slider overlay
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: Colors.transparent,
              inactiveTrackColor: Colors.transparent,
              overlayColor: AppTheme.primary.withValues(alpha: 0.2),
              thumbColor: Colors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              value: positionMs.clamp(0.0, safeMax),
              min: 0.0,
              max: safeMax,
              onChanged: onSeek,
            ),
          ),
        ],
      ),
    );
  }
}
