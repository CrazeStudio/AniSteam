import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/models/anime_models.dart';
import '../theme/app_theme.dart';

class AnimeCard extends StatefulWidget {
  const AnimeCard({
    super.key,
    required this.item,
    required this.onTap,
    this.progressRatio,
    this.episodeBadge,
    this.rank,
  });

  final AnimeItem item;
  final VoidCallback onTap;
  final double? progressRatio;
  final String? episodeBadge;
  final int? rank;

  @override
  State<AnimeCard> createState() => _AnimeCardState();
}

class _AnimeCardState extends State<AnimeCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final hasRank = widget.rank != null;

    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item.posterUrl.isNotEmpty)
            CachedNetworkImage(
              imageUrl: item.posterUrl,
              fit: BoxFit.cover,
              memCacheWidth: 420,
              placeholder: (_, __) => Container(color: AppTheme.surfaceHigh),
              errorWidget: (_, __, ___) => _fallbackPoster(),
            )
          else
            _fallbackPoster(),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.5, 1.0],
                  colors: [Colors.transparent, Color(0xD9060608)],
                ),
              ),
            ),
          ),
          if (widget.episodeBadge != null || item.episodeCount != null)
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.6),
                ),
                child: Text(
                  widget.episodeBadge ?? 'EP ${item.episodeCount}',
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.textPrimary, letterSpacing: 0.2),
                ),
              ),
            ),
          if (item.rating != null && item.rating!.isNotEmpty)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.accent.withValues(alpha: 0.45), width: 0.7),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star_rounded, size: 11, color: AppTheme.accent),
                    const SizedBox(width: 2),
                    Text(
                      item.rating!,
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.accent),
                    ),
                  ],
                ),
              ),
            ),
          if (widget.progressRatio != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: widget.progressRatio!.clamp(0.0, 1.0),
                minHeight: 3.5,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primary),
              ),
            ),
        ],
      ),
    );

    return RepaintBoundary(
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: hasRank
                    ? Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: -6,
                            bottom: -10,
                            child: Text(
                              '${widget.rank}',
                              style: TextStyle(
                                fontSize: 68,
                                fontWeight: FontWeight.w900,
                                height: 0.9,
                                color: Colors.white.withValues(alpha: 0.14),
                                letterSpacing: -3,
                              ),
                            ),
                          ),
                          Positioned.fill(
                            left: 20,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppTheme.border.withValues(alpha: 0.8), width: 0.7),
                              ),
                              child: poster,
                            ),
                          ),
                        ],
                      )
                    : Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.border.withValues(alpha: 0.75), width: 0.7),
                        ),
                        child: poster,
                      ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: EdgeInsets.only(left: hasRank ? 20 : 2),
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12.8,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackPoster() => Container(
        color: AppTheme.surfaceHigh,
        alignment: Alignment.center,
        child: const Icon(Icons.movie_filter_rounded, color: AppTheme.textSecondary, size: 34),
      );
}
