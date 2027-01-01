import 'dart:ui';
import 'package:flutter/material.dart';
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

  @override
  State<PlayerSideSheet> createState() => _PlayerSideSheetState();
}

class _PlayerSideSheetState extends State<PlayerSideSheet> {
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 3);
  }

  @override
  void didUpdateWidget(covariant PlayerSideSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tab = widget.initialTab.clamp(0, 3);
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
                      _tabChip(0, 'Episodes'),
                      const SizedBox(width: 6),
                      _tabChip(1, 'Servers'),
                      const SizedBox(width: 6),
                      _tabChip(2, 'Quality'),
                      const SizedBox(width: 6),
                      _tabChip(3, 'Language'),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(
                          Icons.close_rounded,
                          color: AppTheme.textPrimary,
                          size: 20,
                        ),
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
                    _ => _buildLanguages(),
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
    final languageServers = widget.servers.where((server) {
      final type = server.type.trim().toLowerCase();
      return type == 'sub' || type == 'dub' || type == 'raw' ||
          type.contains('sub') || type.contains('dub');
    }).toList(growable: false);

    if (languageServers.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'This episode has no separate language servers.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
          ),
        ),
      );
    }

    final categories = <String, List<ServerEntry>>{};
    for (final server in languageServers) {
      final category = server.type.trim().toUpperCase();
      categories.putIfAbsent(category, () => <ServerEntry>[]).add(server);
    }

    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        for (final entry in categories.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 7),
            child: Text(
              entry.key,
              style: const TextStyle(
                color: AppTheme.primarySoft,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ),
          for (final server in entry.value) ...[
            _languageServerCard(server),
            const SizedBox(height: 6),
          ],
        ],
      ],
    );
  }

  Widget _languageServerCard(ServerEntry server) {
    final active = widget.selectedServer?.id == server.id &&
        widget.selectedServer?.category == server.category;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => widget.onServerSelected(server),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: active
                ? AppTheme.primary.withValues(alpha: 0.22)
                : AppTheme.surface.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? AppTheme.primary.withValues(alpha: 0.75) : AppTheme.border,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  server.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : AppTheme.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                server.type.toUpperCase(),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                const Icon(Icons.check_circle_rounded, color: AppTheme.primarySoft, size: 18),
              ],
            ],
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
