import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/models/anime_models.dart';
import '../theme/app_theme.dart';

class AnimeCard extends StatelessWidget {
  const AnimeCard({super.key, required this.item, required this.onTap, this.progressRatio, this.episodeBadge});
  final AnimeItem item;
  final VoidCallback onTap;
  final double? progressRatio;
  final String? episodeBadge;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (item.posterUrl.isNotEmpty)
                      CachedNetworkImage(
                        imageUrl: item.posterUrl,
                        fit: BoxFit.cover,
                        memCacheWidth: 360,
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
                            stops: [0.55, 1.0],
                            colors: [Colors.transparent, Color(0xCC090A0F)],
                          ),
                        ),
                      ),
                    ),
                    if (episodeBadge != null || item.episodeCount != null)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.6),
                          ),
                          child: Text(
                            episodeBadge ?? 'EP ${item.episodeCount}',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                          ),
                        ),
                      ),
                    if (item.rating != null && item.rating!.isNotEmpty)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.88), borderRadius: BorderRadius.circular(8)),
                          child: Text(item.rating!, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white)),
                        ),
                      ),
                    if (progressRatio != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progressRatio!.clamp(0.0, 1.0),
                          minHeight: 3.5,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.accent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.w600, height: 1.2),
            ),
          ],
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
