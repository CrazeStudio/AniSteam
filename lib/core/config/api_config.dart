/// Runtime & build-time configuration matching AniSteam-2.
class ApiConfig {
  const ApiConfig._();

  static const String _envBaseUrl = String.fromEnvironment(
    'ANISTEAM_API_BASE',
    defaultValue: 'https://anisteam-api-theta.vercel.app',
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

  static const Duration connectTimeout = Duration(seconds: 8);
  static const Duration readTimeout = Duration(seconds: 22);
  // Combined feeds scrape both providers one after another on the server,
  // so a cold or slow request can take well over 18 seconds.
  static const Duration callTimeout = Duration(seconds: 45);

  static const Duration swrTtl = Duration(minutes: 5);
  static const Duration swrStaleMaxAge = Duration(minutes: 30);
  static const Duration serverCacheTtl = Duration(hours: 24);
  static const Duration resolveCacheTtl = Duration(minutes: 2);
}

/// Runtime & build-time configuration for Mission-Movie API.
class MovieApiConfig {
  const MovieApiConfig._();

  static const String _envBaseUrl = String.fromEnvironment(
    'MOVIE_API_BASE',
    defaultValue: 'https://mission-movie-olive.vercel.app',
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

  static const Duration callTimeout = Duration(seconds: 18);
}

/// API source filter matching AniSteam-2 (`all`, `hianime`, `animesalt`).
enum AnimeProvider {
  all('all', 'All Providers'),
  hianime('hianime', 'HiAnime'),
  animesalt('animesalt', 'AnimeSalt');

  const AnimeProvider(this.id, this.label);

  final String id;
  final String label;

  static AnimeProvider fromId(String? id) {
    final normalized = (id ?? '').toLowerCase().trim();
    for (final p in values) {
      if (p.id == normalized) return p;
    }
    return AnimeProvider.all;
  }
}

/// Feed categories matching AniSteam-2 HomeShelves & API routes.
enum FeedType {
  latest('latest', 'Latest Releases', 'Recently updated across providers'),
  top('top', 'Featured & Top', 'Top-ranked & multi-part hits'),
  catalogue('catalogue', 'Popular Catalogue', 'Full provider highlights'),
  seasons('seasons', 'Seasons & Sequels', 'Returning & seasonal series'),
  movies('movies', 'Movies & Specials', 'Anime films & theatrical cuts');

  const FeedType(this.id, this.label, this.subtitle);

  final String id;
  final String label;
  final String subtitle;
}

/// Watchlist statuses matching AniSteam-2.
enum WatchStatus {
  planned('planned', 'Planned'),
  watching('watching', 'Watching'),
  completed('completed', 'Completed'),
  onHold('on_hold', 'On Hold'),
  dropped('dropped', 'Dropped');

  const WatchStatus(this.id, this.label);

  final String id;
  final String label;

  static WatchStatus fromId(String? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return WatchStatus.planned;
  }
}
