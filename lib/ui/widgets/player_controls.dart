import 'dart:ui' show FontFeature;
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
    return LayoutBuilder(
      builder: (context, constraints) {
        // The portrait player is only 16:9 of the phone width. The full
        // landscape HUD cannot fit there; it used to overflow and cover the
        // picture. Use a compact three-row HUD in that constrained stage.
        final compact = constraints.maxHeight < 280;
        return ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final durationMs = value.duration.inMilliseconds;
            final positionMs = value.position.inMilliseconds
                .clamp(0, durationMs > 0 ? durationMs : 1);
            final progress = durationMs > 0 ? positionMs / durationMs : 0.0;
            final speed = playbackSpeed == playbackSpeed.roundToDouble()
                ? '${playbackSpeed.toInt()}×'
                : '${playbackSpeed}×';

            return IgnorePointer(
              ignoring: false,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, .22, .62, 1],
                    colors: [
                      Color(0xE8000000),
                      Color(0x44000000),
                      Color(0x22000000),
                      Color(0xF0000000),
                    ],
                  ),
                ),
                child: SafeArea(
                  top: isFullscreen,
                  bottom: isFullscreen,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 7 : (isFullscreen ? 18 : 10),
                      compact ? 2 : 6,
                      compact ? 7 : (isFullscreen ? 18 : 10),
                      compact ? 2 : (isFullscreen ? 18 : 8),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildTopBar(context, compact: compact),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _RoundControl(
                              icon: Icons.replay_10_rounded,
                              size: compact ? 30 : (isFullscreen ? 48 : 40),
                              iconSize: compact ? 17 : (isFullscreen ? 27 : 22),
                              onTap: () => onSeekRelative(Duration(seconds: -skipSeconds)),
                              tooltip: 'Rewind $skipSeconds seconds',
                            ),
                            SizedBox(width: compact ? 9 : (isFullscreen ? 24 : 16)),
                            Material(
                              color: AppTheme.primary,
                              shape: const CircleBorder(),
                              elevation: compact ? 4 : 12,
                              shadowColor: AppTheme.primary.withValues(alpha: .35),
                              child: InkWell(
                                onTap: onTogglePlay,
                                customBorder: const CircleBorder(),
                                child: SizedBox(
                                  width: compact ? 44 : (isFullscreen ? 76 : 54),
                                  height: compact ? 44 : (isFullscreen ? 76 : 54),
                                  child: Icon(
                                    value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: compact ? 26 : (isFullscreen ? 42 : 30),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(width: compact ? 9 : (isFullscreen ? 24 : 16)),
                            _RoundControl(
                              icon: Icons.forward_10_rounded,
                              size: compact ? 30 : (isFullscreen ? 48 : 40),
                              iconSize: compact ? 17 : (isFullscreen ? 27 : 22),
                              onTap: () => onSeekRelative(Duration(seconds: skipSeconds)),
                              tooltip: 'Forward $skipSeconds seconds',
                            ),
                          ],
                        ),
                        _buildTimeline(value, progress, compact: compact),
                        if (!compact) ...[
                          const SizedBox(height: 3),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            child: Row(
                              children: [
                                _ActionChip(
                                  icon: Icons.playlist_play_rounded,
                                  label: 'Episodes',
                                  onTap: onOpenEpisodesSheet ?? onOpenSideSheet,
                                ),
                                _ActionChip(
                                  icon: Icons.dns_rounded,
                                  label: serverLabel?.isNotEmpty == true ? serverLabel! : 'Servers',
                                  onTap: onOpenServersSheet ?? onOpenSideSheet,
                                ),
                                _ActionChip(
                                  icon: Icons.high_quality_rounded,
                                  label: qualityLabel,
                                  active: qualityLabel.toLowerCase() != 'auto',
                                  onTap: onOpenQuality ?? onOpenSideSheet,
                                ),
                                if (onCycleSpeed != null)
                                  _ActionChip(
                                    icon: Icons.speed_rounded,
                                    label: speed,
                                    active: playbackSpeed != 1,
                                    onTap: onCycleSpeed!,
                                  ),
                                if (onCycleFit != null)
                                  _ActionChip(
                                    icon: Icons.aspect_ratio_rounded,
                                    label: fitLabel,
                                    onTap: onCycleFit!,
                                  ),
                                if (onLockControls != null)
                                  _ActionChip(
                                    icon: Icons.lock_outline_rounded,
                                    label: 'Lock',
                                    onTap: onLockControls!,
                                  ),
                                _ActionChip(
                                  icon: isFullscreen
                                      ? Icons.fullscreen_exit_rounded
                                      : Icons.fullscreen_rounded,
                                  label: isFullscreen ? 'Exit' : 'Expand',
                                  onTap: onToggleFullscreen,
                                ),
                                if (hasNextEpisode)
                                  _ActionChip(
                                    icon: Icons.skip_next_rounded,
                                    label: 'Next',
                                    onTap: onNextEpisode,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTopBar(BuildContext context, {bool compact = false}) {
    return Row(
      children: [
        _RoundControl(
          icon: Icons.arrow_back_rounded,
          size: compact ? 30 : 42,
          iconSize: compact ? 17 : 22,
          onTap: onBack,
          tooltip: 'Back',
        ),
        SizedBox(width: compact ? 5 : 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 11 : 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.2,
                ),
              ),
              SizedBox(height: compact ? 0 : 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Color(0xFFB6B8C4),
                  fontSize: compact ? 8 : 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Player options',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(
            width: compact ? 28 : 38,
            height: compact ? 28 : 38,
          ),
          onPressed: onOpenSideSheet,
          icon: Icon(
            Icons.more_horiz_rounded,
            color: Colors.white,
            size: compact ? 19 : 23,
          ),
        ),
      ],
    );
  }

  Widget _buildTimeline(
    VideoPlayerValue value,
    double progress, {
    bool compact = false,
  }) {
    final buffered = _maxBufferedMs(value);
    final durationMs = value.duration.inMilliseconds;
    return Column(
      children: [
        SliderTheme(
          data: SliderThemeData(
            trackHeight: compact ? 2 : 3,
            activeTrackColor: AppTheme.primary,
            inactiveTrackColor: Colors.white.withValues(alpha: .22),
            secondaryActiveTrackColor: Colors.white.withValues(alpha: .42),
            thumbColor: Colors.white,
            overlayColor: AppTheme.primary.withValues(alpha: .18),
            thumbShape: RoundSliderThumbShape(enabledThumbRadius: compact ? 3 : 5.5),
            overlayShape: RoundSliderOverlayShape(overlayRadius: compact ? 8 : 13),
          ),
          child: Slider(
            value: progress.clamp(0.0, 1.0),
            secondaryTrackValue: durationMs > 0
                ? (buffered / durationMs).clamp(0.0, 1.0)
                : 0,
            onChanged: durationMs <= 0
                ? null
                : (value) => controller.seekTo(
                      Duration(milliseconds: (durationMs * value).round()),
                    ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 3),
          child: Row(
            children: [
              Text(
                _formatTime(value.position),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 8 : 11,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              Text(
                '-${_formatTime(value.duration - value.position)}',
                style: TextStyle(
                  color: Color(0xFFB6B8C4),
                  fontSize: compact ? 8 : 11,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  double _maxBufferedMs(VideoPlayerValue value) {
    if (value.buffered.isEmpty) return 0;
    return value.buffered
        .map((range) => range.end.inMilliseconds.toDouble())
        .fold<double>(0, (a, b) => a > b ? a : b);
  }

  String _formatTime(Duration value) {
    final seconds = value.inSeconds < 0 ? 0 : value.inSeconds;
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final remainder = seconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = remainder.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.icon,
    required this.size,
    required this.iconSize,
    required this.onTap,
    required this.tooltip,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x990E0F15),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: Colors.white, size: iconSize),
          ),
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: Material(
        color: active
            ? AppTheme.primary.withValues(alpha: .18)
            : const Color(0xB315161E),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: active
                    ? AppTheme.primary.withValues(alpha: .5)
                    : Colors.white.withValues(alpha: .1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: active ? AppTheme.primarySoft : Colors.white70),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : Colors.white.withValues(alpha: .88),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
