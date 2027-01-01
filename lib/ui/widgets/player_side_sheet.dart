import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import '../../core/models/anime_models.dart';
import '../theme/app_theme.dart';

class PlayerSideSheet extends StatefulWidget {
  const PlayerSideSheet({
    super.key,
    required this.episodes,
    required this.currentEpisodeIndex,
    required this.servers,
    required this.selectedServer,
    required this.sources,
    required this.selectedSource,
    required this.onEpisodeSelected,
    required this.onServerSelected,
    required this.onSourceSelected,
    required this.onClose,
    this.initialTab = 0,
    this.videoTracks = const [],
    this.selectedVideoTrackId,
    this.onVideoTrackSelected,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.selectedAudioTrackId,
    this.selectedSubtitleTrackId,
    this.onAudioTrackSelected,
    this.onSubtitleTrackSelected,
    this.brightness = 0.75,
    this.volume = 1.0,
    this.skipSeconds = 10,
    this.fitMode = 'Fit',
    this.autoPlay = true,
    this.embedMode = false,
    this.onBrightnessChanged,
    this.onVolumeChanged,
    this.onSkipSecondsChanged,
    this.onFitModeChanged,
    this.onAutoPlayChanged,
  });

  final List<EpisodeItem> episodes;
  final int currentEpisodeIndex;
  final List<ServerEntry> servers;
  final ServerEntry? selectedServer;
  final List<PlaybackSource> sources;
  final PlaybackSource? selectedSource;
  final ValueChanged<int> onEpisodeSelected;
  final ValueChanged<ServerEntry> onServerSelected;
  final ValueChanged<PlaybackSource> onSourceSelected;
  final VoidCallback onClose;
  final int initialTab;
  final List<mk.VideoTrack> videoTracks;
  final String? selectedVideoTrackId;
  final ValueChanged<mk.VideoTrack>? onVideoTrackSelected;
  final List<mk.AudioTrack> audioTracks;
  final List<mk.SubtitleTrack> subtitleTracks;
  final String? selectedAudioTrackId;
  final String? selectedSubtitleTrackId;
  final ValueChanged<mk.AudioTrack>? onAudioTrackSelected;
  final ValueChanged<mk.SubtitleTrack>? onSubtitleTrackSelected;
  final double brightness;
  final double volume;
  final int skipSeconds;
  final String fitMode;
  final bool autoPlay;
  final bool embedMode;
  final ValueChanged<double>? onBrightnessChanged;
  final ValueChanged<double>? onVolumeChanged;
  final ValueChanged<int>? onSkipSecondsChanged;
  final ValueChanged<String>? onFitModeChanged;
  final ValueChanged<bool>? onAutoPlayChanged;

  @override
  State<PlayerSideSheet> createState() => _PlayerSideSheetState();
}

class _PlayerSideSheetState extends State<PlayerSideSheet> {
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 4);
  }

  @override
  void didUpdateWidget(covariant PlayerSideSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tab = widget.initialTab.clamp(0, 4);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: MediaQuery.sizeOf(context).width < 600 ? double.infinity : 320,
          decoration: BoxDecoration(
            color: AppTheme.bg.withValues(alpha: 0.96),
            border: Border.all(color: AppTheme.border, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 28,
                offset: const Offset(-6, 0),
              ),
            ],
          ),
          child: SafeArea(
            left: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _tabChip(0, 'Episodes'),
                              const SizedBox(width: 6),
                              _tabChip(1, 'Servers'),
                              const SizedBox(width: 6),
                              _tabChip(2, 'Quality'),
                              const SizedBox(width: 6),
                              _tabChip(3, 'Language'),
                              const SizedBox(width: 6),
                              _tabChip(4, 'Settings'),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: AppTheme.textPrimary, size: 20),
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onClose,
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: AppTheme.primary.withValues(alpha: 0.18),
                ),
                Expanded(
                  child: switch (_tab) {
                    0 => _buildEpisodes(),
                    1 => _buildServers(),
                    2 => _buildQualities(),
                    3 => _buildLanguages(),
                    _ => _buildSettings(),
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabChip(int index, String label) {
    final active = _tab == index;
    return InkWell(
      onTap: () => setState(() => _tab = index),
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppTheme.primaryGradient : null,
          color: active ? null : AppTheme.surfaceHigh.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? AppTheme.primary.withValues(alpha: 0.6)
                : AppTheme.border,
            width: 0.8,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: AppTheme.primary.withValues(alpha: 0.35),
                    blurRadius: 10,
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildEpisodes() {
    if (widget.episodes.isEmpty) {
      return const Center(
        child: Text(
          'No episodes',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: widget.episodes.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, index) {
        final ep = widget.episodes[index];
        final active = index == widget.currentEpisodeIndex;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => widget.onEpisodeSelected(index),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                gradient: active
                    ? LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          AppTheme.primary.withValues(alpha: 0.32),
                          AppTheme.primary.withValues(alpha: 0.08),
                        ],
                      )
                    : null,
                color: active ? null : AppTheme.surface.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? AppTheme.primary.withValues(alpha: 0.65)
                      : AppTheme.border.withValues(alpha: 0.7),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: active ? AppTheme.primaryGradient : null,
                      color: active ? null : AppTheme.surfaceHigh,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${ep.number}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: active ? Colors.white : AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ep.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active
                                ? Colors.white
                                : AppTheme.textPrimary,
                          ),
                        ),
                        if (ep.isFiller) ...[
                          const SizedBox(height: 3),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: AppTheme.accent.withValues(alpha: 0.55),
                                width: 0.7,
                              ),
                            ),
                            child: const Text(
                              'FILLER',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (active)
                    const Icon(
                      Icons.play_arrow_rounded,
                      color: AppTheme.primarySoft,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildServers() {
    if (widget.servers.isEmpty) {
      return const Center(
        child: Text(
          'No servers available',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: widget.servers.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, index) {
        final s = widget.servers[index];
        final active = widget.selectedServer?.id == s.id &&
            widget.selectedServer?.category == s.category;
        final cat = s.category.toUpperCase();
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => widget.onServerSelected(s),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.primary.withValues(alpha: 0.22)
                    : AppTheme.surface.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? AppTheme.primary.withValues(alpha: 0.7)
                      : AppTheme.border.withValues(alpha: 0.7),
                  width: 0.8,
                ),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: AppTheme.primary.withValues(alpha: 0.22),
                          blurRadius: 12,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: active ? Colors.white : AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _categoryColor(cat).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _categoryColor(cat).withValues(alpha: 0.55),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            cat,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                              color: _categoryColor(cat),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (active)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: AppTheme.primarySoft,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLanguages() {
    if (widget.embedMode) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Text(
            'This provider is using its embedded player. Change audio and subtitle languages in that player’s own menu.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.4),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
      children: [
        _trackSectionTitle('AUDIO LANGUAGE'),
        _trackOption(
          title: 'Auto (preferred language)',
          subtitle: 'Let the player choose the audio track',
          selected: widget.selectedAudioTrackId == 'auto',
          onTap: () => widget.onAudioTrackSelected?.call(mk.AudioTrack.auto()),
        ),
        if (widget.audioTracks.isEmpty)
          _trackEmpty('No selectable audio tracks were exposed by this stream.')
        else
          for (final track in widget.audioTracks)
            _trackOption(
              title: _trackLabel(track.title, track.language, 'Audio'),
              subtitle: track.language ?? 'Audio track · ID ${track.id}',
              selected: widget.selectedAudioTrackId == track.id,
              onTap: () => widget.onAudioTrackSelected?.call(track),
            ),
        const SizedBox(height: 18),
        _trackSectionTitle('SUBTITLES'),
        _trackOption(
          title: 'Off',
          subtitle: 'Disable subtitles',
          selected: widget.selectedSubtitleTrackId == 'no',
          onTap: () => widget.onSubtitleTrackSelected?.call(mk.SubtitleTrack.no()),
        ),
        _trackOption(
          title: 'Auto',
          subtitle: 'Use the stream default',
          selected: widget.selectedSubtitleTrackId == 'auto',
          onTap: () => widget.onSubtitleTrackSelected?.call(mk.SubtitleTrack.auto()),
        ),
        if (widget.subtitleTracks.isEmpty)
          _trackEmpty('No selectable subtitle tracks were exposed by this stream.')
        else
          for (final track in widget.subtitleTracks)
            _trackOption(
              title: _trackLabel(track.title, track.language, 'Subtitle'),
              subtitle: track.language ?? 'Subtitle track · ID ${track.id}',
              selected: widget.selectedSubtitleTrackId == track.id,
              onTap: () => widget.onSubtitleTrackSelected?.call(track),
            ),
      ],
    );
  }

  String _trackLabel(String? title, String? language, String fallback) {
    final cleanTitle = title?.trim() ?? '';
    final cleanLanguage = language?.trim() ?? '';
    if (cleanTitle.isNotEmpty && cleanLanguage.isNotEmpty &&
        cleanTitle.toLowerCase() != cleanLanguage.toLowerCase()) {
      return '$cleanLanguage · $cleanTitle';
    }
    if (cleanLanguage.isNotEmpty) return cleanLanguage;
    if (cleanTitle.isNotEmpty) return cleanTitle;
    return fallback;
  }

  Widget _trackSectionTitle(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 7),
    child: Text(
      title,
      style: const TextStyle(
        color: AppTheme.primarySoft,
        fontSize: 10,
        fontWeight: FontWeight.w800,
        letterSpacing: 1,
      ),
    ),
  );

  Widget _trackEmpty(String message) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 7, 4, 12),
    child: Text(
      message,
      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
    ),
  );

  Widget _trackOption({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? AppTheme.primary.withValues(alpha: 0.18)
            : AppTheme.surface.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? AppTheme.primary.withValues(alpha: 0.65) : AppTheme.border,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      )),
                      const SizedBox(height: 3),
                      Text(subtitle, style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 10,
                      )),
                    ],
                  ),
                ),
                if (selected)
                  const Icon(Icons.check_circle_rounded, color: AppTheme.primarySoft, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQualities() {
    if (widget.sources.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Auto quality active.\nAdditional resolutions will appear once the stream resolves.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
          ),
        ),
      );
    }

    final onlyAuto = widget.sources.length == 1 &&
        widget.sources.first.quality.toLowerCase() == 'auto';

    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        for (var i = 0; i < widget.sources.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _buildQualityCard(widget.sources[i]),
        ],
        if (widget.videoTracks.where((track) => track.id != 'auto' && track.id != 'no').length > 1) ...[
          const SizedBox(height: 18),
          _trackSectionTitle('VIDEO RENDITION'),
          _trackOption(
            title: 'Auto (adaptive)',
            subtitle: 'Let the player choose the video rendition',
            selected: widget.selectedVideoTrackId == 'auto',
            onTap: () => widget.onVideoTrackSelected?.call(mk.VideoTrack.auto()),
          ),
          for (final track in widget.videoTracks.where((track) => track.id != 'auto' && track.id != 'no'))
            _trackOption(
              title: _videoTrackLabel(track),
              subtitle: [
                if (track.codec?.isNotEmpty == true) track.codec!,
                if (track.fps != null && track.fps! > 0) '${track.fps!.toStringAsFixed(0)} FPS',
                if (track.bitrate != null && track.bitrate! > 0) '${(track.bitrate! / 1000000).toStringAsFixed(1)} Mbps',
              ].join(' · '),
              selected: widget.selectedVideoTrackId == track.id,
              onTap: () => widget.onVideoTrackSelected?.call(track),
            ),
        ],
        if (onlyAuto) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceHigh.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border, width: 0.7),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  color: AppTheme.accent,
                  size: 16,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'This server provides a single adaptive Auto stream. Switch servers for manual resolution options.',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11.5,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSettings() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
      children: [
        _trackSectionTitle('DISPLAY'),
        Row(
          children: [
            const Expanded(child: Text('Screen brightness', style: TextStyle(color: AppTheme.textPrimary, fontSize: 12))),
            Text('${(widget.brightness * 100).round()}%', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
          ],
        ),
        Slider(
          value: widget.brightness.clamp(0.05, 1.0).toDouble(),
          onChanged: widget.onBrightnessChanged,
        ),
        Row(
          children: [
            const Expanded(child: Text('Stream volume', style: TextStyle(color: AppTheme.textPrimary, fontSize: 12))),
            Text('${(widget.volume * 100).round()}%', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
          ],
        ),
        Slider(
          value: widget.volume.clamp(0.0, 1.0).toDouble(),
          onChanged: widget.onVolumeChanged,
        ),
        const SizedBox(height: 14),
        _trackSectionTitle('DOUBLE-TAP SEEK INTERVAL'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final seconds in [5, 10, 15, 30, 45, 60])
              ChoiceChip(
                label: Text('${seconds}s'),
                selected: widget.skipSeconds == seconds,
                onSelected: (_) => widget.onSkipSecondsChanged?.call(seconds),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _trackSectionTitle('VIDEO ASPECT RATIO'),
        Wrap(
          spacing: 6,
          children: [
            for (final mode in ['Fit', 'Fill', '16:9'])
              ChoiceChip(
                label: Text(mode),
                selected: widget.fitMode == mode,
                onSelected: (_) => widget.onFitModeChanged?.call(mode),
              ),
          ],
        ),
        const SizedBox(height: 14),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-play next episode', style: TextStyle(color: AppTheme.textPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
          subtitle: const Text('Start the next episode after the countdown', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10)),
          value: widget.autoPlay,
          onChanged: widget.onAutoPlayChanged,
        ),
      ],
    );
  }

  String _videoTrackLabel(mk.VideoTrack track) {
    final width = track.w ?? 0;
    final height = track.h ?? 0;
    if (width > 0 && height > 0) return '${width}×${height}';
    if (height > 0) return '${height}p';
    return track.title?.trim().isNotEmpty == true
        ? track.title!.trim()
        : 'Video track ${track.id}';
  }

  Widget _buildQualityCard(PlaybackSource src) {
    final active = widget.selectedSource?.url == src.url;
    final formatLabel = src.format.name.toUpperCase();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => widget.onSourceSelected(src),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: active
                ? AppTheme.primary.withValues(alpha: 0.24)
                : AppTheme.surface.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? AppTheme.primary.withValues(alpha: 0.85)
                  : AppTheme.border.withValues(alpha: 0.7),
              width: active ? 1.1 : 0.8,
            ),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: AppTheme.primary.withValues(alpha: 0.35),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  gradient: active ? AppTheme.primaryGradient : null,
                  color: active ? null : AppTheme.surfaceHigh,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  src.quality,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: active ? Colors.white : AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceHigh.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppTheme.border,
                          width: 0.7,
                        ),
                      ),
                      child: Text(
                        formatLabel,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    if (!src.isEmbed) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.success.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: AppTheme.success.withValues(alpha: 0.5),
                            width: 0.7,
                          ),
                        ),
                        child: const Text(
                          'DIRECT',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                            color: AppTheme.success,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (active)
                const Icon(
                  Icons.check_circle_rounded,
                  color: AppTheme.primarySoft,
                  size: 20,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'DUB':
        return AppTheme.accent;
      case 'RAW':
        return AppTheme.success;
      default:
        return AppTheme.primarySoft;
    }
  }
}
