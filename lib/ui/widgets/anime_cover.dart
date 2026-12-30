import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/api/anilist_covers.dart';
import '../theme/app_theme.dart';

/// Cover order: AniList, then the feed's poster, then a placeholder.
class AnimeCover extends StatefulWidget {
  const AnimeCover({super.key, required this.title, required this.fallbackUrl});

  final String title;
  final String fallbackUrl;

  @override
  State<AnimeCover> createState() => _AnimeCoverState();
}

class _AnimeCoverState extends State<AnimeCover> {
  late Future<String?> _cover;

  @override
  void initState() {
    super.initState();
    _cover = AniListCovers.instance.find(widget.title);
  }

  @override
  void didUpdateWidget(AnimeCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _cover = AniListCovers.instance.find(widget.title);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        key: ValueKey(widget.title),
        future: _cover,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return _blank();
          final primary = snapshot.data;
          final fallback = _image(widget.fallbackUrl, _placeholder());
          return primary == null ? fallback : _image(primary, fallback);
        },
      );

  Widget _image(String url, Widget onError) {
    if (url.isEmpty) return onError;
    return _RetryImage(key: ValueKey(url), url: url, onError: onError);
  }

  Widget _blank() => Container(color: AppTheme.surfaceHigh);

  Widget _placeholder() => Container(
        color: AppTheme.surfaceHigh,
        alignment: Alignment.center,
        child: const Icon(Icons.movie_filter_rounded, color: AppTheme.textSecondary, size: 34),
      );
}

/// Network image that retries once before giving up.
class _RetryImage extends StatefulWidget {
  const _RetryImage({super.key, required this.url, required this.onError});

  final String url;
  final Widget onError;

  @override
  State<_RetryImage> createState() => _RetryImageState();
}

class _RetryImageState extends State<_RetryImage> {
  int _attempt = 0;
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    _retrying = true;
    await Future<void>.delayed(const Duration(seconds: 1));
    await CachedNetworkImage.evictFromCache(widget.url);
    if (mounted) setState(() => _attempt = 1);
  }

  @override
  Widget build(BuildContext context) => CachedNetworkImage(
        key: ValueKey(_attempt),
        imageUrl: widget.url,
        fit: BoxFit.cover,
        memCacheWidth: 420,
        placeholder: (_, __) => Container(color: AppTheme.surfaceHigh),
        errorWidget: (_, __, ___) {
          if (_attempt > 0) return widget.onError;
          _retry();
          return Container(color: AppTheme.surfaceHigh);
        },
      );
}
