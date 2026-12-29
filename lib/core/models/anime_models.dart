import '../config/api_config.dart';
import '../utils/header_validator.dart';

class AnimeItem {
  const AnimeItem({
    required this.id,
    required this.title,
    required this.posterUrl,
    this.bannerUrl,
    this.provider = AnimeProvider.hianime,
    this.type,
    this.status,
    this.rating,
    this.year,
    this.episodeCount,
    this.subCount,
    this.dubCount,
    this.synopsis,
    this.genres = const [],
  });

  final String id;
  final String title;
  final String posterUrl;
  final String? bannerUrl;
  final AnimeProvider provider;
  final String? type;
  final String? status;
  final String? rating;
  final String? year;
  final int? episodeCount;
  final int? subCount;
  final int? dubCount;
  final String? synopsis;
  final List<String> genres;

  factory AnimeItem.fromJson(
    Map<String, dynamic> json, {
    AnimeProvider fallbackProvider = AnimeProvider.hianime,
  }) {
    final rawEpisodes = json['episodes'];
    int? epCount;
    int? subCount;
    int? dubCount;

    if (rawEpisodes is int) {
      epCount = rawEpisodes;
    } else if (rawEpisodes is Map<String, dynamic>) {
      subCount = _asInt(rawEpisodes['sub']);
      dubCount = _asInt(rawEpisodes['dub']);
      epCount = _asInt(rawEpisodes['total']) ?? subCount ?? dubCount;
    }

    final rawGenres = json['genres'];
    final genres = <String>[];
    if (rawGenres is List) {
      for (final g in rawGenres) {
        if (g != null && g.toString().trim().isNotEmpty) {
          genres.add(g.toString().trim());
        }
      }
    }

    final poster = _firstNonEmpty([
      json['poster'],
      json['image'],
      json['thumbnail'],
      json['cover'],
    ]);

    final banner = _firstNonEmpty([
      json['banner'],
      json['cover'],
      json['backdrop'],
    ]);

    return AnimeItem(
      id: (json['id'] ?? json['slug'] ?? json['url'] ?? '').toString(),
      title: _firstNonEmpty([json['title'], json['name'], json['jname']]),
      posterUrl: poster,
      bannerUrl: banner.isNotEmpty ? banner : null,
      provider: AnimeProvider.fromId(
        json['provider']?.toString() ?? fallbackProvider.id,
      ),
      type: json['type']?.toString(),
      status: json['status']?.toString(),
      rating: json['rating']?.toString() ?? json['score']?.toString(),
      year: json['year']?.toString() ?? json['releaseDate']?.toString(),
      episodeCount: epCount ?? _asInt(json['totalEpisodes']),
      subCount: subCount ?? _asInt(json['sub']),
      dubCount: dubCount ?? _asInt(json['dub']),
      synopsis: json['description']?.toString() ?? json['synopsis']?.toString(),
      genres: genres,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'poster': posterUrl,
        if (bannerUrl != null) 'banner': bannerUrl,
        'provider': provider.id,
        if (type != null) 'type': type,
        if (status != null) 'status': status,
        if (rating != null) 'rating': rating,
        if (year != null) 'year': year,
        if (episodeCount != null) 'totalEpisodes': episodeCount,
        if (subCount != null) 'sub': subCount,
        if (dubCount != null) 'dub': dubCount,
        if (synopsis != null) 'description': synopsis,
        if (genres.isNotEmpty) 'genres': genres,
      };
}

class EpisodeItem {
  const EpisodeItem({
    required this.id,
    required this.number,
    this.title,
    this.isFiller = false,
  });

  final String id;
  final int number;
  final String? title;
  final bool isFiller;

  String get displayTitle =>
      (title != null && title!.trim().isNotEmpty) ? title!.trim() : 'Episode $number';

  factory EpisodeItem.fromJson(Map<String, dynamic> json, int fallbackNumber) {
    final numVal = _asInt(json['number']) ?? _asInt(json['episode']) ?? fallbackNumber;
    return EpisodeItem(
      id: (json['episodeId'] ?? json['id'] ?? '$numVal').toString(),
      number: numVal,
      title: json['title']?.toString() ?? json['name']?.toString(),
      isFiller: json['isFiller'] == true,
    );
  }
}

class AnimeDetails {
  const AnimeDetails({required this.anime, required this.episodes, this.related = const []});
  final AnimeItem anime;
  final List<EpisodeItem> episodes;
  final List<AnimeItem> related;
}

class ServerEntry {
  const ServerEntry({required this.id, required this.name, required this.category, this.headers = const {}});
  final String id;
  final String name;
  final String category;
  final Map<String, String> headers;

  factory ServerEntry.fromJson(Map<String, dynamic> json, {String fallbackCategory = 'sub'}) {
    final rawHeaders = json['headers'];
    return ServerEntry(
      id: (json['serverId'] ?? json['id'] ?? json['serverName'] ?? json['name'] ?? '').toString(),
      name: (json['serverName'] ?? json['name'] ?? json['server'] ?? 'Server').toString(),
      category: (json['category'] ?? json['type'] ?? fallbackCategory).toString().toLowerCase(),
      headers: rawHeaders is Map<String, dynamic> ? HeaderValidator.sanitize(rawHeaders) : const {},
    );
  }
}

enum StreamFormat { hls, dash, mp4, unknown }

class PlaybackSource {
  const PlaybackSource({
    required this.url,
    required this.format,
    this.quality = 'Auto',
    this.headers = const {},
    this.subtitles = const [],
    this.introStart,
    this.introEnd,
    this.outroStart,
    this.outroEnd,
  });

  final String url;
  final StreamFormat format;
  final String quality;
  final Map<String, String> headers;
  final List<SubtitleTrack> subtitles;
  final int? introStart;
  final int? introEnd;
  final int? outroStart;
  final int? outroEnd;
}

class SubtitleTrack {
  const SubtitleTrack({required this.url, required this.label, this.isDefault = false});
  final String url;
  final String label;
  final bool isDefault;
}

class PagedFeed {
  const PagedFeed({required this.items, required this.page, required this.hasNextPage});
  final List<AnimeItem> items;
  final int page;
  final bool hasNextPage;
}

class WatchProgress {
  const WatchProgress({
    required this.anime,
    required this.episodeId,
    required this.episodeNumber,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.updatedAtMillis,
  });

  final AnimeItem anime;
  final String episodeId;
  final int episodeNumber;
  final int positionSeconds;
  final int durationSeconds;
  final int updatedAtMillis;

  double get ratio => durationSeconds <= 0 ? 0 : (positionSeconds / durationSeconds).clamp(0.0, 1.0);

  factory WatchProgress.fromJson(Map<String, dynamic> json) => WatchProgress(
        anime: AnimeItem.fromJson(Map<String, dynamic>.from(json['anime'] as Map)),
        episodeId: (json['episodeId'] ?? '').toString(),
        episodeNumber: _asInt(json['episodeNumber']) ?? 1,
        positionSeconds: _asInt(json['positionSeconds']) ?? 0,
        durationSeconds: _asInt(json['durationSeconds']) ?? 0,
        updatedAtMillis: _asInt(json['updatedAtMillis']) ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'anime': anime.toJson(),
        'episodeId': episodeId,
        'episodeNumber': episodeNumber,
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
        'updatedAtMillis': updatedAtMillis,
      };
}

int? _asInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is double) return value.toInt();
  return int.tryParse(value.toString());
}

String _firstNonEmpty(List<dynamic> candidates) {
  for (final c in candidates) {
    if (c == null) continue;
    final s = c.toString().trim();
    if (s.isNotEmpty) return s;
  }
  return '';
}
