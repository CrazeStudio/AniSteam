import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/anime_models.dart';
import '../utils/header_validator.dart';

class AniSteamApiException implements Exception {
  const AniSteamApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode != null ? 'AniSteamApiException($statusCode): $message' : message;
}

/// Exact API client mirroring `CrazeStudio/AniSteam-2` `AniSteamApi.kt`.
class AniSteamApi {
  AniSteamApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<Map<String, dynamic>> health() => _getJson(_buildUri('/api/health'));

  Future<Map<String, dynamic>> providers() => _getJson(_buildUri('/api/providers'));

  Future<PagedFeed> latest({
    String source = 'all',
    int page = 1,
  }) =>
      _parseFeed(
        source == 'hianime' || source == 'animesalt' ? '/api/$source/latest' : '/api/latest',
        query: {if (source != 'hianime' && source != 'animesalt') 'source': 'all', 'page': '$page'},
        page: page,
        fallbackProvider: AnimeProvider.fromId(source),
      );

  Future<PagedFeed> top({
    String source = 'all',
    String? q,
    int page = 1,
  }) =>
      _parseFeed(
        source == 'hianime' || source == 'animesalt' ? '/api/$source/top' : '/api/top',
        query: {
          if (source != 'hianime' && source != 'animesalt') 'source': 'all',
          if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
          'page': '$page',
        },
        page: page,
        fallbackProvider: AnimeProvider.fromId(source),
      );

  Future<PagedFeed> catalogue({
    String source = 'all',
    String? q,
    int page = 1,
  }) =>
      _parseFeed(
        source == 'hianime' || source == 'animesalt' ? '/api/$source/catalogue' : '/api/catalogue',
        query: {
          if (source != 'hianime' && source != 'animesalt') 'source': 'all',
          if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
          'page': '$page',
        },
        page: page,
        fallbackProvider: AnimeProvider.fromId(source),
      );

  Future<PagedFeed> fetchFeed({
    required AnimeProvider provider,
    required FeedType feed,
    int page = 1,
  }) {
    final source = provider.id;
    return switch (feed) {
      FeedType.latest => latest(source: source, page: page),
      FeedType.top => top(source: source, page: page),
      FeedType.catalogue => catalogue(source: source, page: page),
      FeedType.seasons => catalogue(source: source, q: 'season', page: page),
      FeedType.movies => top(source: source, q: 'movie', page: page),
    };
  }

  Future<PagedFeed> search({
    required AnimeProvider provider,
    required String query,
    int page = 1,
  }) {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return Future.value(PagedFeed(items: const [], page: page, hasNextPage: false));
    }
    if (provider == AnimeProvider.animesalt) {
      return _parseFeed(
        '/api/animesalt/search',
        query: {'q': cleanQuery, 'page': '$page'},
        page: page,
        fallbackProvider: AnimeProvider.animesalt,
      );
    }
    return _parseFeed(
      '/api/search',
      query: {'q': cleanQuery, 'page': '$page'},
      page: page,
      fallbackProvider: provider == AnimeProvider.all ? AnimeProvider.hianime : provider,
    );
  }

  Future<AnimeDetails> fetchDetails({required AnimeItem item}) async {
    if (item.isAnimeSalt && item.url != null) {
      final detailsJson = await _getJson(
        _buildUri('/api/animesalt/details', query: {'url': item.url!}),
      );
      final episodesJson = await _getJson(
        _buildUri('/api/animesalt/episodes', query: {'url': item.url!}),
      );
      return _parseDetails(detailsJson, episodesJson, AnimeProvider.animesalt, item);
    }

    final slug = item.lookupSlug;
    final detailsJson = await _getJson(_buildUri('/api/anime/${Uri.encodeComponent(slug)}'));
    final data = _unwrapData(detailsJson);
    final animeId = (data['id'] ?? data['animeId'] ?? item.id).toString();
    final episodesJson = await _getJson(
      _buildUri('/api/anime/${Uri.encodeComponent(animeId)}/episodes'),
    );
    return _parseDetails(detailsJson, episodesJson, item.provider, item);
  }

  Future<List<ServerEntry>> fetchServers({
    required AnimeItem anime,
    required EpisodeItem episode,
  }) async {
    if (anime.isAnimeSalt && (episode.url ?? anime.url) != null) {
      final payload = await _getJson(
        _buildUri('/api/animesalt/streams', query: {'url': episode.url ?? anime.url!}),
      );
      final data = _unwrapData(payload);
      final rawList = _extractList(data, ['streams', 'servers', 'sources', 'results']);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map((e) => ServerEntry.fromJson(e, fallbackType: 'sub'))
          .toList(growable: false);
    }

    final payload = await _getJson(
      _buildUri('/api/episode/${Uri.encodeComponent(episode.id)}/servers'),
    );
    final data = _unwrapData(payload);
    final rawServers = _extractList(data, ['servers', 'results']);
    return rawServers
        .whereType<Map<String, dynamic>>()
        .map((e) => ServerEntry.fromJson(e, fallbackType: 'unknown'))
        .toList(growable: false);
  }

  /// Calls `GET api/episode/sources?serverId=<serverId>` and returns the playable `embed` URL.
  Future<String> fetchEmbedUrl({required String serverId}) async {
    final payload = await _getJson(
      _buildUri('/api/episode/sources', query: {'serverId': serverId}),
    );
    final data = _unwrapData(payload);
    final embed = (data['embed'] ?? payload['embed'] ?? '').toString().trim();
    if (embed.isEmpty) {
      throw const AniSteamApiException('The API did not return a playable embed URL.');
    }
    return embed;
  }

  Future<PagedFeed> _parseFeed(
    String path, {
    required Map<String, String> query,
    required int page,
    required AnimeProvider fallbackProvider,
  }) async {
    final payload = await _getJson(_buildUri(path, query: query));
    final data = _unwrapData(payload);
    final rawItems = _extractList(data, ['results', 'items', 'animes', 'data']);
    final items = rawItems
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(
              e,
              fallbackProvider: fallbackProvider == AnimeProvider.all
                  ? AnimeProvider.hianime
                  : fallbackProvider,
            ))
        .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
        .toList(growable: false);

    final hasNext = payload['hasNextPage'] == true ||
        payload['has_next_page'] == true ||
        data['hasNextPage'] == true ||
        data['nextPage'] != null ||
        items.length >= 20;

    return PagedFeed(items: items, page: page, hasNextPage: hasNext);
  }

  AnimeDetails _parseDetails(
    Map<String, dynamic> detailsJson,
    Map<String, dynamic> episodesJson,
    AnimeProvider provider,
    AnimeItem fallback,
  ) {
    final data = _unwrapData(detailsJson);
    final infoMap = data['anime'] is Map<String, dynamic>
        ? data['anime'] as Map<String, dynamic>
        : data;
    final parsed = AnimeItem.fromJson(infoMap, fallbackProvider: provider);
    final anime = parsed.title.isEmpty ? fallback : parsed;

    final epData = _unwrapData(episodesJson);
    final episodes = <EpisodeItem>[];
    final rawEpisodes = _extractList(epData, ['episodes', 'episodeList', 'results']);
    if (rawEpisodes.isNotEmpty) {
      for (var i = 0; i < rawEpisodes.length; i++) {
        final entry = rawEpisodes[i];
        if (entry is Map<String, dynamic>) {
          episodes.add(EpisodeItem.fromJson(entry, i + 1));
        }
      }
    } else {
      // AnimeSalt may nest episodes inside `seasons[].episodes`.
      final rawEpSeasons = _extractList(epData, ['seasons']);
      for (final season in rawEpSeasons) {
        if (season is Map<String, dynamic>) {
          final nested = _extractList(season, ['episodes']);
          for (var i = 0; i < nested.length; i++) {
            final entry = nested[i];
            if (entry is Map<String, dynamic>) {
              episodes.add(EpisodeItem.fromJson(entry, episodes.length + 1));
            }
          }
        }
      }
    }

    final rawRelated = _extractList(data, ['related', 'recommendations', 'relatedAnimes']);
    final related = rawRelated
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(e, fallbackProvider: provider))
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);

    final rawSeasons = _extractList(data, ['seasons']);
    final seasons = rawSeasons
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(e, fallbackProvider: provider))
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);

    return AnimeDetails(
      anime: anime,
      episodes: episodes,
      related: related,
      seasons: seasons,
    );
  }

  Map<String, dynamic> _unwrapData(Map<String, dynamic> payload) {
    if (payload['data'] is Map<String, dynamic>) {
      return payload['data'] as Map<String, dynamic>;
    }
    return payload;
  }

  Uri _buildUri(String path, {Map<String, String>? query}) {
    final base = Uri.parse(ApiConfig.baseUrl);
    final mergedPath = '${base.path}$path'.replaceAll('//', '/');
    return base.replace(
      path: mergedPath,
      queryParameters: (query != null && query.isNotEmpty) ? query : null,
    );
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    http.Response response;
    try {
      response = await _client
          .get(
            uri,
            headers: HeaderValidator.sanitize(const {
              'Accept': 'application/json',
              'User-Agent': 'AniSteam-Flutter/2.0',
            }),
          )
          .timeout(ApiConfig.callTimeout);
    } catch (e) {
      throw AniSteamApiException('Network error for ${uri.host}${uri.path}: $e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String detail = '';
      try {
        final err = jsonDecode(response.body);
        if (err is Map && err['error'] is Map && err['error']['message'] != null) {
          detail = ' — ${err['error']['message']}';
        }
      } catch (_) {}
      throw AniSteamApiException(
        'HTTP ${response.statusCode} on ${uri.path}$detail',
        statusCode: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is List) return {'results': decoded};
      throw AniSteamApiException('Unexpected JSON shape from ${uri.path}');
    } on FormatException {
      throw AniSteamApiException('Invalid JSON from ${uri.host}${uri.path}');
    }
  }

  List<dynamic> _extractList(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final val = map[key];
      if (val is List) return val;
    }
    return const [];
  }

  void dispose() => _client.close();
}
