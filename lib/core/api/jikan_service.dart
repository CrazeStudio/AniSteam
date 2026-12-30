import 'dart:convert';
import 'package:http/http.dart' as http;

class JikanEpisodeMeta {
  const JikanEpisodeMeta({
    required this.number,
    this.title,
    this.thumbnailUrl,
    this.isFiller = false,
    this.isRecap = false,
  });

  final int number;
  final String? title;
  final String? thumbnailUrl;
  final bool isFiller;
  final bool isRecap;

  JikanEpisodeMeta copyWith({
    int? number,
    String? title,
    String? thumbnailUrl,
    bool? isFiller,
    bool? isRecap,
  }) {
    return JikanEpisodeMeta(
      number: number ?? this.number,
      title: title ?? this.title,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      isFiller: isFiller ?? this.isFiller,
      isRecap: isRecap ?? this.isRecap,
    );
  }
}

class JikanAnimeMeta {
  const JikanAnimeMeta({
    required this.malId,
    required this.title,
    this.posterUrl,
    this.bannerUrl,
    this.synopsis,
    this.score,
    this.year,
    this.status,
    this.genres = const [],
    this.episodes = const {},
  });

  final int malId;
  final String title;
  final String? posterUrl;
  final String? bannerUrl;
  final String? synopsis;
  final double? score;
  final int? year;
  final String? status;
  final List<String> genres;
  final Map<int, JikanEpisodeMeta> episodes;

  JikanAnimeMeta copyWith({
    int? malId,
    String? title,
    String? posterUrl,
    String? bannerUrl,
    String? synopsis,
    double? score,
    int? year,
    String? status,
    List<String>? genres,
    Map<int, JikanEpisodeMeta>? episodes,
  }) {
    return JikanAnimeMeta(
      malId: malId ?? this.malId,
      title: title ?? this.title,
      posterUrl: posterUrl ?? this.posterUrl,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      synopsis: synopsis ?? this.synopsis,
      score: score ?? this.score,
      year: year ?? this.year,
      status: status ?? this.status,
      genres: genres ?? this.genres,
      episodes: episodes ?? this.episodes,
    );
  }
}

class JikanService {
  JikanService({http.Client? client}) : _client = client ?? http.Client();

  static const String _baseUrl = 'https://api.jikan.moe/v4';
  static const Duration _timeout = Duration(seconds: 8);
  static const Map<String, String> _headers = {
    'Accept': 'application/json',
  };

  static final Map<String, JikanAnimeMeta> _animeCache = {};
  static final Map<int, Map<int, JikanEpisodeMeta>> _episodeCache = {};

  final http.Client _client;

  Future<JikanAnimeMeta?> fetchAnimeMeta(String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;

    final cacheKey = trimmed.toLowerCase();
    final cached = _animeCache[cacheKey];
    if (cached != null) return cached;

    try {
      final uri = Uri.parse('$_baseUrl/anime').replace(
        queryParameters: {'q': trimmed, 'limit': '1'},
      );
      final response = await _client.get(uri, headers: _headers).timeout(_timeout);
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;

      final data = decoded['data'];
      if (data is! List || data.isEmpty) return null;

      final item = data.first;
      if (item is! Map<String, dynamic>) return null;

      final malId = _parseInt(item['mal_id']);
      if (malId == null) return null;

      final images = item['images'] as Map<String, dynamic>?;
      final jpg = images?['jpg'] as Map<String, dynamic>?;
      final webp = images?['webp'] as Map<String, dynamic>?;
      final trailer = item['trailer'] as Map<String, dynamic>?;
      final trailerImages = trailer?['images'] as Map<String, dynamic>?;

      final posterUrl = _nonEmptyString(jpg?['large_image_url']) ??
          _nonEmptyString(jpg?['image_url']);
      final bannerUrl = _nonEmptyString(trailerImages?['maximum_image_url']) ??
          _nonEmptyString(webp?['large_image_url']) ??
          posterUrl;

      final genresList = <String>[];
      final rawGenres = item['genres'];
      if (rawGenres is List) {
        for (final g in rawGenres) {
          if (g is Map<String, dynamic>) {
            final name = _nonEmptyString(g['name']);
            if (name != null) genresList.add(name);
          }
        }
      }

      final meta = JikanAnimeMeta(
        malId: malId,
        title: _nonEmptyString(item['title']) ?? trimmed,
        posterUrl: posterUrl,
        bannerUrl: bannerUrl,
        synopsis: _nonEmptyString(item['synopsis']),
        score: _parseDouble(item['score']),
        year: _parseInt(item['year']),
        status: _nonEmptyString(item['status']),
        genres: genresList,
      );

      _animeCache[cacheKey] = meta;
      return meta;
    } catch (_) {
      return null;
    }
  }

  Future<Map<int, JikanEpisodeMeta>> fetchEpisodesMeta(int malId) async {
    if (malId <= 0) return {};

    final cached = _episodeCache[malId];
    if (cached != null) return cached;

    final merged = <int, JikanEpisodeMeta>{};

    try {
      final episodesUri = Uri.parse('$_baseUrl/anime/$malId/episodes');
      final response =
          await _client.get(episodesUri, headers: _headers).timeout(_timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['data'] is List) {
          for (final raw in decoded['data'] as List) {
            if (raw is! Map<String, dynamic>) continue;
            final number = _parseInt(raw['mal_id']);
            if (number == null) continue;
            merged[number] = JikanEpisodeMeta(
              number: number,
              title: _nonEmptyString(raw['title']),
              isFiller: raw['filler'] == true,
              isRecap: raw['recap'] == true,
            );
          }
        }
      }
    } catch (_) {
      // Ignore episode metadata errors so videos/episodes can still be tried.
    }

    try {
      final videosUri = Uri.parse('$_baseUrl/anime/$malId/videos/episodes');
      final response =
          await _client.get(videosUri, headers: _headers).timeout(_timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['data'] is List) {
          for (final raw in decoded['data'] as List) {
            if (raw is! Map<String, dynamic>) continue;
            final number = _parseInt(raw['mal_id']);
            if (number == null) continue;
            final images = raw['images'] as Map<String, dynamic>?;
            final jpg = images?['jpg'] as Map<String, dynamic>?;
            final thumb = _nonEmptyString(jpg?['image_url']);
            final title = _nonEmptyString(raw['title']);

            final existing = merged[number];
            if (existing != null) {
              merged[number] = existing.copyWith(
                thumbnailUrl: thumb ?? existing.thumbnailUrl,
                title: existing.title ?? title,
              );
            } else {
              merged[number] = JikanEpisodeMeta(
                number: number,
                title: title,
                thumbnailUrl: thumb,
              );
            }
          }
        }
      }
    } catch (_) {
      // Ignore episode thumbnail errors cleanly.
    }

    if (merged.isNotEmpty) {
      _episodeCache[malId] = merged;
    }
    return merged;
  }

  static int? _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static double? _parseDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static String? _nonEmptyString(dynamic value) {
    if (value is String) {
      final t = value.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }
}
