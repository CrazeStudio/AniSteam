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

class AniSteamApi {
  AniSteamApi({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<PagedFeed> fetchFeed({
    required AnimeProvider provider,
    required FeedType feed,
    int page = 1,
  }) async {
    final uri = _buildUri('/${provider.id}/${feed.id}', query: {'page': '$page'});
    final payload = await _getJson(uri);
    final rawItems = _extractList(payload, ['results', 'items', 'animes', 'data']);
    final items = rawItems
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(e, fallbackProvider: provider))
        .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
        .toList(growable: false);
    final hasNext = payload['hasNextPage'] == true ||
        payload['has_next_page'] == true ||
        payload['nextPage'] != null;
    return PagedFeed(items: items, page: page, hasNextPage: hasNext);
  }

  Future<PagedFeed> search({
    required AnimeProvider provider,
    required String query,
    int page = 1,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return PagedFeed(items: const [], page: page, hasNextPage: false);
    }
    final uri = _buildUri('/${provider.id}/search', query: {'q': cleanQuery, 'page': '$page'});
    final payload = await _getJson(uri);
    final rawItems = _extractList(payload, ['results', 'animes', 'items', 'data']);
    final items = rawItems
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(e, fallbackProvider: provider))
        .where((e) => e.id.isNotEmpty && e.title.isNotEmpty)
        .toList(growable: false);
    final hasNext = payload['hasNextPage'] == true || payload['has_next_page'] == true;
    return PagedFeed(items: items, page: page, hasNextPage: hasNext);
  }

  Future<AnimeDetails> fetchDetails({
    required AnimeProvider provider,
    required String animeId,
  }) async {
    final uri = _buildUri('/${provider.id}/info', query: {'id': animeId});
    final payload = await _getJson(uri);
    final data = payload['data'] is Map<String, dynamic>
        ? payload['data'] as Map<String, dynamic>
        : payload;
    final infoMap = data['anime'] is Map<String, dynamic>
        ? data['anime'] as Map<String, dynamic>
        : data;
    final anime = AnimeItem.fromJson(infoMap, fallbackProvider: provider);
    final rawEpisodes = _extractList(data, ['episodes', 'episodeList']);
    final episodes = <EpisodeItem>[];
    for (var i = 0; i < rawEpisodes.length; i++) {
      final entry = rawEpisodes[i];
      if (entry is Map<String, dynamic>) {
        episodes.add(EpisodeItem.fromJson(entry, i + 1));
      }
    }
    final rawRelated = _extractList(data, ['related', 'recommendations', 'relatedAnimes']);
    final related = rawRelated
        .whereType<Map<String, dynamic>>()
        .map((e) => AnimeItem.fromJson(e, fallbackProvider: provider))
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
    return AnimeDetails(anime: anime, episodes: episodes, related: related);
  }

  Future<List<ServerEntry>> fetchServers({
    required AnimeProvider provider,
    required String episodeId,
  }) async {
    final uri = _buildUri('/${provider.id}/servers', query: {'episodeId': episodeId});
    final payload = await _getJson(uri);
    final data = payload['data'] is Map<String, dynamic>
        ? payload['data'] as Map<String, dynamic>
        : payload;
    final servers = <ServerEntry>[];
    for (final category in ['sub', 'dub', 'raw']) {
      final list = data[category];
      if (list is List) {
        for (final entry in list) {
          if (entry is Map<String, dynamic>) {
            servers.add(ServerEntry.fromJson(entry, fallbackCategory: category));
          }
        }
      }
    }
    if (servers.isEmpty) {
      final flat = _extractList(data, ['servers', 'results']);
      for (final entry in flat) {
        if (entry is Map<String, dynamic>) {
          servers.add(ServerEntry.fromJson(entry));
        }
      }
    }
    return servers;
  }

  Future<Map<String, dynamic>> fetchSourcesRaw({
    required AnimeProvider provider,
    required String episodeId,
    required String server,
    required String category,
  }) async {
    final uri = _buildUri(
      '/${provider.id}/sources',
      query: {'episodeId': episodeId, 'server': server, 'category': category},
    );
    return _getJson(uri);
  }

  Uri _buildUri(String path, {Map<String, String>? query}) {
    final base = Uri.parse(ApiConfig.baseUrl);
    final mergedPath = '${base.path}$path'.replaceAll('//', '/');
    return base.replace(path: mergedPath, queryParameters: query);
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
          .timeout(ApiConfig.connectTimeout);
    } catch (e) {
      throw AniSteamApiException('Network error: $e');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AniSteamApiException('Server returned HTTP ${response.statusCode}', statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is List) return {'results': decoded};
      throw const AniSteamApiException('Unexpected JSON shape');
    } on FormatException {
      throw const AniSteamApiException('Invalid JSON response');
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
