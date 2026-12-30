import '../api/anisteam_api.dart';
import '../config/api_config.dart';
import '../models/anime_models.dart';

class _CacheEntry<T> {
  _CacheEntry(this.value, this.storedAt);
  final T value;
  final DateTime storedAt;
  bool get isFresh => DateTime.now().difference(storedAt) <= ApiConfig.swrTtl;
  bool get isUsable => DateTime.now().difference(storedAt) <= ApiConfig.swrStaleMaxAge;
}

/// Repository implementing Stale-While-Revalidate (SWR) caching and request coalescing.
class AniSteamRepository {
  AniSteamRepository({AniSteamApi? api}) : _api = api ?? AniSteamApi();
  final AniSteamApi _api;
  final Map<String, _CacheEntry<dynamic>> _cache = {};
  final Map<String, Future<dynamic>> _inFlight = {};

  Future<PagedFeed> getFeed({
    required AnimeProvider provider,
    required FeedType feed,
    int page = 1,
    bool forceRefresh = false,
  }) =>
      _fetchSwr<PagedFeed>(
        key: 'feed:${provider.id}:${feed.id}:$page',
        forceRefresh: forceRefresh,
        fetcher: () => _api.fetchFeed(provider: provider, feed: feed, page: page),
      );

  Future<PagedFeed> search({
    required AnimeProvider provider,
    required String query,
    int page = 1,
    bool forceRefresh = false,
  }) =>
      _fetchSwr<PagedFeed>(
        key: 'search:${provider.id}:${query.trim().toLowerCase()}:$page',
        forceRefresh: forceRefresh,
        fetcher: () => _api.search(provider: provider, query: query, page: page),
      );

  Future<AnimeDetails> getDetails({
    required AnimeItem item,
    bool forceRefresh = false,
  }) =>
      _fetchSwr<AnimeDetails>(
        key: 'details:${item.provider.id}:${item.lookupSlug}',
        forceRefresh: forceRefresh,
        fetcher: () => _api.fetchDetails(item: item),
      );

  Future<T> _fetchSwr<T>({
    required String key,
    required bool forceRefresh,
    required Future<T> Function() fetcher,
  }) async {
    final existing = _cache[key];
    if (!forceRefresh && existing != null && existing.value is T) {
      if (existing.isFresh) return existing.value as T;
      if (existing.isUsable) {
        // Background refresh: keep showing the stale value if it fails.
        _coalesce<T>(key, fetcher).then<void>((_) {}, onError: (_) {});
        return existing.value as T;
      }
    }
    return _coalesce<T>(key, fetcher);
  }

  Future<T> _coalesce<T>(String key, Future<T> Function() fetcher) {
    final active = _inFlight[key];
    if (active != null) return active.then((value) => value as T);
    final future = fetcher().then((result) {
      _cache[key] = _CacheEntry<T>(result, DateTime.now());
      return result;
    }).whenComplete(() {
      // Block body on purpose: remove() returns this same future, and returning
      // it from whenComplete would make the request wait on itself forever.
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  void clearCache() => _cache.clear();
  int get cacheEntryCount => _cache.length;
  void dispose() {
    _cache.clear();
    _inFlight.clear();
    _api.dispose();
  }
}
