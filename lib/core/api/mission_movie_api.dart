import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../utils/header_validator.dart';

class MissionMovieApiException implements Exception {
  const MissionMovieApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode != null
      ? 'MissionMovieApiException($statusCode): $message'
      : message;
}

class MovieItem {
  const MovieItem({
    required this.id,
    required this.title,
    required this.mediaType,
    required this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.year,
    this.rating,
    this.watchUrl,
    this.source = 'TMDB',
  });

  final int id;
  final String title;
  final String mediaType; // 'movie' | 'tv'
  final String posterUrl;
  final String? backdropUrl;
  final String? overview;
  final String? year;
  final String? rating;
  final String? watchUrl;
  final String source;

  bool get isTv => mediaType == 'tv';

  static String _resolveImageUrl(dynamic raw, {required String tmdbPrefix}) {
    final value = (raw ?? '').toString().trim();
    if (value.isEmpty) return '';
    if (value.startsWith('/')) return '$tmdbPrefix$value';
    return value;
  }

  static String? _resolveOptionalImageUrl(
    dynamic raw, {
    required String tmdbPrefix,
  }) {
    final resolved = _resolveImageUrl(raw, tmdbPrefix: tmdbPrefix);
    return resolved.isEmpty ? null : resolved;
  }

  static int _parseInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse((raw ?? '').toString().trim()) ?? 0;
  }

  static String? _extractYear(Map<String, dynamic> json) {
    final explicit = (json['year'] ?? '').toString().trim();
    if (explicit.isNotEmpty) return explicit;
    final date = (json['release_date'] ?? json['first_air_date'] ?? '')
        .toString()
        .trim();
    if (date.length >= 4) return date.substring(0, 4);
    return null;
  }

  static String? _extractRating(Map<String, dynamic> json) {
    final raw = json['rating'] ?? json['vote_average'];
    if (raw == null) return null;
    if (raw is num) {
      if (raw <= 0) return null;
      return raw.toStringAsFixed(1);
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final parsed = double.tryParse(text);
    if (parsed != null && parsed <= 0) return null;
    return parsed != null ? parsed.toStringAsFixed(1) : text;
  }

  factory MovieItem.fromJson(
    Map<String, dynamic> json, {
    String defaultSource = 'TMDB',
  }) {
    final rawType = (json['media_type'] ?? json['mediaType'] ?? json['type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final inferredType = rawType == 'tv' ||
            (rawType.isEmpty &&
                (json['first_air_date'] != null ||
                    (json['name'] != null && json['title'] == null)))
        ? 'tv'
        : 'movie';

    final title = (json['title'] ??
            json['name'] ??
            json['original_title'] ??
            json['original_name'] ??
            '')
        .toString()
        .trim();

    final posterUrl = _resolveImageUrl(
      json['poster'] ?? json['poster_path'],
      tmdbPrefix: 'https://image.tmdb.org/t/p/w500',
    );
    final backdropUrl = _resolveOptionalImageUrl(
      json['backdrop'] ?? json['backdrop_path'],
      tmdbPrefix: 'https://image.tmdb.org/t/p/w1280',
    );

    final rawOverview = (json['description'] ?? json['overview'] ?? '')
        .toString()
        .trim();
    final rawWatchUrl = (json['url'] ?? json['watchUrl'] ?? json['watch_url'] ?? '')
        .toString()
        .trim();
    final source = (json['source'] ?? '').toString().trim();

    return MovieItem(
      id: _parseInt(json['id']),
      title: title.isEmpty ? 'Untitled' : title,
      mediaType: inferredType,
      posterUrl: posterUrl,
      backdropUrl: backdropUrl,
      overview: rawOverview.isEmpty ? null : rawOverview,
      year: _extractYear(json),
      rating: _extractRating(json),
      watchUrl: rawWatchUrl.isEmpty ? null : rawWatchUrl,
      source: source.isEmpty ? defaultSource : source,
    );
  }
}

class MovieSeason {
  const MovieSeason({
    required this.seasonNumber,
    required this.name,
    required this.episodeCount,
    this.posterUrl,
    this.airDate,
  });

  final int seasonNumber;
  final String name;
  final int episodeCount;
  final String? posterUrl;
  final String? airDate;

  factory MovieSeason.fromJson(Map<String, dynamic> json) {
    final seasonNumber = MovieItem._parseInt(
      json['season_number'] ?? json['seasonNumber'] ?? json['number'],
    );
    final rawName = (json['name'] ?? json['title'] ?? '').toString().trim();
    final episodeCount = MovieItem._parseInt(
      json['episode_count'] ?? json['episodeCount'],
    );
    final posterUrl = MovieItem._resolveOptionalImageUrl(
      json['poster_url'] ?? json['posterUrl'] ?? json['poster_path'] ?? json['poster'],
      tmdbPrefix: 'https://image.tmdb.org/t/p/w500',
    );
    final rawAirDate = (json['air_date'] ?? json['airDate'] ?? '').toString().trim();

    return MovieSeason(
      seasonNumber: seasonNumber,
      name: rawName.isEmpty ? 'Season $seasonNumber' : rawName,
      episodeCount: episodeCount,
      posterUrl: posterUrl,
      airDate: rawAirDate.isEmpty ? null : rawAirDate,
    );
  }
}

class MovieEpisode {
  const MovieEpisode({
    required this.episodeNumber,
    required this.name,
    this.overview,
    this.stillUrl,
    this.airDate,
    this.runtimeMinutes,
    this.rating,
  });

  final int episodeNumber;
  final String name;
  final String? overview;
  final String? stillUrl;
  final String? airDate;
  final int? runtimeMinutes;
  final String? rating;

  factory MovieEpisode.fromJson(Map<String, dynamic> json) {
    final episodeNumber = MovieItem._parseInt(
      json['episode_number'] ?? json['episodeNumber'] ?? json['number'],
    );
    final rawName = (json['name'] ?? json['title'] ?? '').toString().trim();
    final rawOverview = (json['overview'] ?? json['description'] ?? '').toString().trim();
    final stillUrl = MovieItem._resolveOptionalImageUrl(
      json['still_url'] ?? json['stillUrl'] ?? json['still_path'] ?? json['still'],
      tmdbPrefix: 'https://image.tmdb.org/t/p/w500',
    );
    final rawAirDate = (json['air_date'] ?? json['airDate'] ?? '').toString().trim();

    int? runtimeMinutes;
    final rawRuntime = json['runtime'] ?? json['runtime_minutes'] ?? json['runtimeMinutes'];
    if (rawRuntime is num && rawRuntime > 0) {
      runtimeMinutes = rawRuntime.toInt();
    } else if (rawRuntime is String) {
      final parsed = int.tryParse(rawRuntime.trim());
      if (parsed != null && parsed > 0) runtimeMinutes = parsed;
    }

    return MovieEpisode(
      episodeNumber: episodeNumber,
      name: rawName.isEmpty ? 'Episode $episodeNumber' : rawName,
      overview: rawOverview.isEmpty ? null : rawOverview,
      stillUrl: stillUrl,
      airDate: rawAirDate.isEmpty ? null : rawAirDate,
      runtimeMinutes: runtimeMinutes,
      rating: MovieItem._extractRating(json),
    );
  }
}

class MovieDetails {
  const MovieDetails({
    required this.item,
    this.tagline,
    this.runtimeMinutes,
    this.status,
    this.genres = const [],
    this.cast = const [],
    this.similar = const [],
    this.recommendations = const [],
    this.seasonCount = 0,
    this.seasons = const [],
  });

  final MovieItem item;
  final String? tagline;
  final int? runtimeMinutes;
  final String? status;
  final List<String> genres;
  final List<String> cast;
  final List<MovieItem> similar;
  final List<MovieItem> recommendations;
  final int seasonCount;
  final List<MovieSeason> seasons;

  factory MovieDetails.fromJson(
    Map<String, dynamic> json, {
    String fallbackType = 'movie',
  }) {
    final data = json['details'] is Map
        ? Map<String, dynamic>.from(json['details'] as Map)
        : json;
    final enriched = Map<String, dynamic>.from(data);
    enriched.putIfAbsent('media_type', () => fallbackType);

    final rawTagline = (data['tagline'] ?? '').toString().trim();
    final rawStatus = (data['status'] ?? '').toString().trim();

    int? runtime;
    final rawRuntime = data['runtime'] ?? data['runtimeMinutes'];
    if (rawRuntime is num && rawRuntime > 0) {
      runtime = rawRuntime.toInt();
    } else if (rawRuntime is String) {
      runtime = int.tryParse(rawRuntime.trim());
    } else if (data['episode_run_time'] is List &&
        (data['episode_run_time'] as List).isNotEmpty) {
      final first = (data['episode_run_time'] as List).first;
      if (first is num && first > 0) runtime = first.toInt();
    }

    final genres = <String>[];
    if (data['genres'] is List) {
      for (final g in data['genres'] as List) {
        if (g is Map && g['name'] != null) {
          final name = g['name'].toString().trim();
          if (name.isNotEmpty) genres.add(name);
        } else if (g is String && g.trim().isNotEmpty) {
          genres.add(g.trim());
        }
      }
    }

    final cast = <String>[];
    final rawCast = data['cast'] ??
        (data['credits'] is Map ? (data['credits'] as Map)['cast'] : null);
    if (rawCast is List) {
      for (final c in rawCast) {
        if (c is Map && c['name'] != null) {
          final name = c['name'].toString().trim();
          if (name.isNotEmpty) cast.add(name);
        } else if (c is String && c.trim().isNotEmpty) {
          cast.add(c.trim());
        }
      }
    }

    List<MovieItem> parseRelated(dynamic node) {
      final list = node is Map ? node['results'] : node;
      if (list is! List) return const [];
      return list
          .whereType<Map>()
          .map(
            (m) => MovieItem.fromJson(
              Map<String, dynamic>.from(m),
              defaultSource: 'TMDB',
            ),
          )
          .toList(growable: false);
    }

    final seasons = <MovieSeason>[];
    final rawSeasonList = data['seasons'] ?? json['seasons'];
    if (rawSeasonList is List) {
      for (final s in rawSeasonList) {
        if (s is Map) {
          seasons.add(MovieSeason.fromJson(Map<String, dynamic>.from(s)));
        }
      }
    }

    int seasonCount = 0;
    final rawSeasons = data['number_of_seasons'] ?? data['seasonCount'];
    if (rawSeasons is num) {
      seasonCount = rawSeasons.toInt();
    } else if (rawSeasons is String) {
      seasonCount = int.tryParse(rawSeasons.trim()) ?? 0;
    } else if (seasons.isNotEmpty) {
      seasonCount = seasons.length;
    }

    return MovieDetails(
      item: MovieItem.fromJson(enriched, defaultSource: 'TMDB'),
      tagline: rawTagline.isEmpty ? null : rawTagline,
      runtimeMinutes: runtime,
      status: rawStatus.isEmpty ? null : rawStatus,
      genres: genres,
      cast: cast,
      similar: parseRelated(data['similar'] ?? json['similar']),
      recommendations: parseRelated(
        data['recommendations'] ?? json['recommendations'],
      ),
      seasonCount: seasonCount,
      seasons: seasons,
    );
  }
}

class MoviePlayerCandidate {
  const MoviePlayerCandidate({
    required this.provider,
    required this.embedUrl,
    required this.status,
    required this.playbackConfirmed,
    this.finalEmbedUrl,
    this.directMedia,
    this.httpStatus,
  });

  final String provider;
  final String embedUrl;
  final String status;
  final bool playbackConfirmed;
  final String? finalEmbedUrl;
  final String? directMedia;
  final int? httpStatus;

  bool get isOnline => status.toLowerCase() == 'online';
  bool get hasDirectMedia => directMedia != null && directMedia!.isNotEmpty;
  String get bestEmbedUrl =>
      (finalEmbedUrl != null && finalEmbedUrl!.isNotEmpty)
          ? finalEmbedUrl!
          : embedUrl;

  factory MoviePlayerCandidate.fromJson(Map<String, dynamic> json) {
    final provider = (json['provider'] ?? json['name'] ?? 'Unknown')
        .toString()
        .trim();
    final embedUrl = (json['embedUrl'] ?? json['embed_url'] ?? json['url'] ?? '')
        .toString()
        .trim();
    final status = (json['status'] ?? '').toString().trim();
    final rawConfirmed = json['playbackConfirmed'] ?? json['playback_confirmed'];
    final playbackConfirmed = rawConfirmed == true ||
        rawConfirmed?.toString().toLowerCase() == 'true';

    final rawFinalEmbed =
        (json['final_embed_url'] ?? json['finalEmbedUrl'] ?? '')
            .toString()
            .trim();
    final rawDirectMedia =
        (json['direct_media'] ?? json['directMedia'] ?? '').toString().trim();

    int? httpStatus;
    final rawHttpStatus = json['http_status'] ?? json['httpStatus'];
    if (rawHttpStatus is num) {
      httpStatus = rawHttpStatus.toInt();
    } else if (rawHttpStatus is String) {
      httpStatus = int.tryParse(rawHttpStatus.trim());
    }

    return MoviePlayerCandidate(
      provider: provider.isEmpty ? 'Unknown' : provider,
      embedUrl: embedUrl,
      status: status.isEmpty ? 'unknown' : status,
      playbackConfirmed: playbackConfirmed,
      finalEmbedUrl: rawFinalEmbed.isEmpty ? null : rawFinalEmbed,
      directMedia: rawDirectMedia.isEmpty ? null : rawDirectMedia,
      httpStatus: httpStatus,
    );
  }
}

class MissionMovieApi {
  MissionMovieApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Uri _buildUri(String path, [Map<String, String>? query]) {
    final base = MovieApiConfig.baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$base$cleanPath');
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final headers = HeaderValidator.sanitize({
      'Accept': 'application/json',
    });

    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: headers)
          .timeout(MovieApiConfig.callTimeout);
    } catch (e) {
      throw MissionMovieApiException(
        'Request failed for ${uri.host}${uri.path}: $e',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String detail = '';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          detail = (decoded['error'] ?? decoded['message'] ?? '')
              .toString()
              .trim();
        }
      } catch (_) {
        // Ignore non-JSON error bodies.
      }
      final suffix = detail.isNotEmpty ? ' - $detail' : '';
      throw MissionMovieApiException(
        'HTTP ${response.statusCode} for ${uri.host}${uri.path}$suffix',
        statusCode: response.statusCode,
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw MissionMovieApiException(
        'Invalid JSON response from ${uri.host}${uri.path}',
        statusCode: response.statusCode,
      );
    }

    if (decoded is! Map) {
      throw MissionMovieApiException(
        'Unexpected JSON payload from ${uri.host}${uri.path}',
        statusCode: response.statusCode,
      );
    }

    final map = Map<String, dynamic>.from(decoded);
    if (map['ok'] == false) {
      final err = (map['error'] ?? map['message'] ?? 'Request rejected by API')
          .toString()
          .trim();
      throw MissionMovieApiException(
        'API error for ${uri.host}${uri.path}: $err',
        statusCode: response.statusCode,
      );
    }
    return map;
  }

  List<MovieItem> _parseMovieList(
    Map<String, dynamic> json, {
    required String defaultSource,
  }) {
    final raw = json['results'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (m) => MovieItem.fromJson(
            Map<String, dynamic>.from(m),
            defaultSource: defaultSource,
          ),
        )
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> health() => _getJson(_buildUri('/api/health'));

  Future<List<MovieItem>> trending({
    String type = 'all',
    int limit = 20,
  }) async {
    final json = await _getJson(
      _buildUri('/api/trending', {
        'type': type,
        'limit': '$limit',
      }),
    );
    return _parseMovieList(json, defaultSource: 'TMDB');
  }

  Future<List<MovieItem>> searchTmdb(
    String query, {
    int limit = 20,
  }) async {
    final json = await _getJson(
      _buildUri('/api/search', {
        'q': query,
        'limit': '$limit',
      }),
    );
    return _parseMovieList(json, defaultSource: 'TMDB');
  }

  Future<List<MovieItem>> searchWowMovie(
    String query, {
    int limit = 20,
  }) async {
    final json = await _getJson(
      _buildUri('/api/wowmovie/search', {
        'q': query,
        'limit': '$limit',
      }),
    );
    return _parseMovieList(json, defaultSource: 'WowMovie');
  }

  Future<MovieDetails> details({
    required int id,
    required String type,
  }) async {
    final json = await _getJson(
      _buildUri('/api/details', {
        'id': '$id',
        'type': type,
      }),
    );
    final itemMap = json['item'] is Map<String, dynamic> ? json['item'] as Map<String, dynamic> : json;
    return MovieDetails.fromJson(itemMap, fallbackType: type);
  }

  Future<List<MovieEpisode>> episodes({
    required int id,
    required int season,
  }) async {
    final json = await _getJson(
      _buildUri('/api/episodes', {
        'id': '$id',
        'season': '$season',
      }),
    );
    final raw = json['episodes'] ?? json['results'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => MovieEpisode.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  }

  Future<List<MoviePlayerCandidate>> embedCandidates({
    required int id,
    required String type,
    int? season,
    int? episode,
    bool verify = true,
  }) async {
    final query = <String, String>{
      'id': '$id',
      'type': type,
      if (season != null) 'season': '$season',
      if (episode != null) 'episode': '$episode',
      if (verify) 'verify': '1',
    };
    final json = await _getJson(_buildUri('/api/embed', query));
    final raw = json['players'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (m) => MoviePlayerCandidate.fromJson(Map<String, dynamic>.from(m)),
        )
        .where((c) => c.embedUrl.isNotEmpty)
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> fetchPage(String url) => _getJson(
        _buildUri('/api/fetch', {'url': url}),
      );
}
