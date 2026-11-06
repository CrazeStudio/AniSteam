import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import 'motion.dart';
import 'tokens.dart';

const kPosterGrid = SliverGridDelegateWithFixedCrossAxisCount(
  crossAxisCount: 2,
  mainAxisSpacing: 14,
  crossAxisSpacing: 12,
  childAspectRatio: 0.58,
);

class AniSteamLogo extends StatelessWidget {
  const AniSteamLogo({super.key, this.size = 34});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.28),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF282F3E), Color(0xFF11141C)],
          ),
          border: Border.all(color: lime.withValues(alpha: 0.7), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: lime.withValues(alpha: 0.18),
              blurRadius: size * 0.35,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(Icons.play_arrow_rounded, color: const Color(0xFFFF7A18), size: size * 0.88),
            Positioned(
              top: size * 0.17,
              right: size * 0.20,
              child: Container(
                width: size * 0.20,
                height: size * 0.055,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(size)),
              ),
            ),
            Positioned(
              bottom: size * 0.22,
              right: size * 0.18,
              child: Container(
                width: size * 0.15,
                height: size * 0.05,
                decoration: BoxDecoration(color: const Color(0xFFFFB15A), borderRadius: BorderRadius.circular(size)),
              ),
            ),
          ],
        ),
      );
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AniSteamLogo(size: 34),
          SizedBox(width: 10),
          Text(
            'AniSteam',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 19,
              letterSpacing: -0.3,
            ),
          ),
        ],
      );
}

/// Logo with two expanding sonar rings.
class LogoLoader extends StatefulWidget {
  const LogoLoader({super.key, this.size = 56});
  final double size;

  @override
  State<LogoLoader> createState() => _LogoLoaderState();
}

class _LogoLoaderState extends State<LogoLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _ring(double p) {
    final s = widget.size;
    return Opacity(
      opacity: ((1 - p) * 0.7).clamp(0.0, 1.0).toDouble(),
      child: Transform.scale(
        scale: 1 + 1.3 * p,
        child: Container(
          width: s,
          height: s,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: lime, width: 2 * (1 - p) + 0.5),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.size * 2.4;
    return SizedBox(
      width: box,
      height: box,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Stack(alignment: Alignment.center, children: [
          _ring(_c.value),
          _ring((_c.value + 0.5) % 1.0),
          Transform.scale(
            scale: 1 + 0.06 * math.sin(_c.value * 2 * math.pi),
            child: AniSteamLogo(size: widget.size),
          ),
        ]),
      ),
    );
  }
}

class PosterPlaceholder extends StatelessWidget {
  const PosterPlaceholder({super.key});
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF171B26), Color(0xFF10131B)],
          ),
        ),
        child: const Center(
          child: Icon(Icons.movie_outlined, color: Color(0xFF5A6273), size: 42),
        ),
      );
}

/// Network poster that fades in once decoded instead of popping in.
class PosterImage extends StatelessWidget {
  const PosterImage({super.key, required this.url, this.cacheWidth, this.fit = BoxFit.cover});
  final String url;
  final int? cacheWidth;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return const PosterPlaceholder();
    return Stack(fit: StackFit.expand, children: [
      const ColoredBox(color: Color(0xFF161A25)),
      Image.network(
        url,
        cacheWidth: cacheWidth,
        fit: fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        frameBuilder: (context, child, frame, wasSync) {
          if (wasSync) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 460),
            curve: Curves.easeOut,
            child: child,
          );
        },
        errorBuilder: (_, __, ___) => const PosterPlaceholder(),
      ),
    ]);
  }
}

class AnimeCard extends StatelessWidget {
  const AnimeCard({
    super.key,
    required this.anime,
    required this.onTap,
    required this.heroTag,
  });
  final Anime anime;
  final VoidCallback onTap;
  final String heroTag;

  @override
  Widget build(BuildContext context) {
    final cacheWidth = (MediaQuery.sizeOf(context).width * .5 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(240, 640)
        .toInt();
    final isToonStream = anime.source.toLowerCase().contains('toonstream');
    final sourceColor = isToonStream ? emerald : warm;

    return Pressable(
      onTap: onTap,
      scale: 0.965,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Hero(
                      tag: heroTag,
                      child: PosterImage(url: anime.image, cacheWidth: cacheWidth),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: hairlineLight, width: 1),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 74,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.5),
                                Colors.black.withValues(alpha: 0.92),
                              ],
                              stops: const [0.0, 0.5, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: const Color(0xCC0E1118),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: sourceColor.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5.5,
                              height: 5.5,
                              decoration: BoxDecoration(
                                color: sourceColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4.5),
                            Text(
                              anime.source.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 8.5,
                                letterSpacing: 0.8,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xB3000000),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                        ),
                        child: const Icon(Icons.play_arrow_rounded, color: lime, size: 18),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            anime.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13,
              height: 1.25,
              letterSpacing: -0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.icon, this.trailing});
  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          if (icon != null) ...[
            Icon(icon, color: lime, size: 20),
            const SizedBox(width: 8),
          ],
          Text(
            text,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 800),
                curve: Motion.emphasized,
                builder: (context, v, _) => Container(
                  width: 48 * v,
                  height: 2,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [lime, Color(0x00B8F35A)],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      );
}

class _PosterSkeleton extends StatelessWidget {
  const _PosterSkeleton();
  @override
  Widget build(BuildContext context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: ShimmerBox(radius: 18)),
          SizedBox(height: 9),
          ShimmerBox(height: 12, width: 110, radius: 6),
          SizedBox(height: 6),
          ShimmerBox(height: 9, width: 60, radius: 5),
        ],
      );
}

class SkeletonGrid extends StatelessWidget {
  const SkeletonGrid({super.key, this.count = 6, this.shrink = false, this.padding = EdgeInsets.zero});
  final int count;
  final bool shrink;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => GridView.builder(
        shrinkWrap: shrink,
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        itemCount: count,
        gridDelegate: kPosterGrid,
        itemBuilder: (_, __) => const _PosterSkeleton(),
      );
}

class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Shimmer(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const ShimmerBox(radius: 24, height: 195),
            const SizedBox(height: 24),
            const ShimmerBox(width: 170, height: 20, radius: 8),
            const SizedBox(height: 14),
            SkeletonGrid(count: 6, shrink: true),
          ]),
        ),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.retry});
  final String message;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    final networkFailure = message.contains('Failed host lookup') ||
        message.contains('SocketException') ||
        message.contains('No address associated with hostname');
    final shown = networkFailure
        ? 'AniSteam could not reach its service. Check your internet connection and try again in a moment.'
        : message.replaceFirst('Exception: ', '');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: FadeSlideIn(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Floating(child: Icon(Icons.cloud_off_rounded, size: 48, color: warm)),
            const SizedBox(height: 14),
            const Text('Could not load data', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 7),
            Text(shown, textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.4)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: retry,
              style: FilledButton.styleFrom(
                backgroundColor: surfaceHigh,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: hairline),
                ),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ]),
        ),
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    required this.title,
    required this.message,
    this.icon = Icons.video_library_outlined,
    this.action,
  });
  final String title, message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: FadeSlideIn(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Floating(child: Icon(icon, size: 48, color: const Color(0xFF6E7585))),
              const SizedBox(height: 14),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 7),
              Text(message, textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.45)),
              if (action != null) ...[
                const SizedBox(height: 18),
                action!,
              ],
            ]),
          ),
        ),
      );
}
