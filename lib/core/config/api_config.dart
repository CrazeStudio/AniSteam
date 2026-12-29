/// Runtime & build-time configuration for AniSteam.
class ApiConfig {
  const ApiConfig._();

  static const String _envBaseUrl = String.fromEnvironment(
    'ANISTEAM_API_BASE',
    defaultValue: 'https://anisteam-api-sooty.vercel.app',
  );

  static String _runtimeBaseUrl = _envBaseUrl;

  static String get baseUrl => _normalize(_runtimeBaseUrl);

  static void setRuntimeBaseUrl(String? url) {
    if (url == null || url.trim().isEmpty) {
      _runtimeBaseUrl = _envBaseUrl;
      return;
    }
    _runtimeBaseUrl = _normalize(url);
  }

  static String _normalize(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static const Duration connectTimeout = Duration(seconds: 12);
  static const Duration swrTtl = Duration(minutes: 5);
  static const Duration swrStaleMaxAge = Duration(minutes: 30);
}

enum AnimeProvider {
  hianime('hianime', 'HiAnime'),
  animesalt('animesalt', 'AnimeSalt');

  const AnimeProvider(this.id, this.label);
  final String id;
  final String label;

  static AnimeProvider fromId(String? id) {
    for (final p in values) {
      if (p.id == id) return p;
    }
    return AnimeProvider.hianime;
  }
}

enum FeedType {
  latest('latest', 'Latest Episodes'),
  top('top', 'Top Anime'),
  catalogue('catalogue', 'Catalogue');

  const FeedType(this.id, this.label);
  final String id;
  final String label;
}
