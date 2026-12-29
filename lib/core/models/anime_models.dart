import '../config/api_config.dart';
import '../utils/header_validator.dart';

class AnimeItem {
  const AnimeItem({
    required this.id,
    required this.title,
    required this.posterUrl,
    this.slug,
    this.url,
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
  final String? slug;
  final String? url;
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

  bool get isAnimeSalt =>
      provider == AnimeProvider.animesalt ||
      (url != null && url!.toLowerCase().contains('animesalt'));

  /// Matches AniSteam-2 `detailCacheKey` (`Uri.parse(url).lastPathSegment` for HiAnime).
  String get lookupSlug {
    if (slug != null && slug!.trim().isNotEmpty && !slug!.contains('://')) {
      return slug!.trim();
    }
    if (url != null && url!.trim().isNotEmpty) {
      final parsed = Uri.tryParse(url!.trim());
      if (parsed != null && parsed.pathSegments.isNotEmpty) {
        final nonEmpty = parsed.pathSegments.where((s) => s.trim().isNotEmpty).toList();
        if (nonEmpty.isNotEmpty) return nonEmpty.last.trim();
      }
    }
    if (id.contains('://')) {
      final parsed = Uri.tryParse(id.trim());
      if (parsed != null && parsed.pathSegments.isNotEmpty) {
        final nonEmpty = parsed.pathSegments.where((s) => s.trim().isNotEmpty).toList();
        if (nonEmpty.isNotEmpty) return nonEmpty.last.trim();
      }
    }
    return id.trim();
  }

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

    final genres = _parseStringList(json['genres'] ?? json['genre'] ?? json['tags']);

    final rawSource = (json['source'] ?? json['provider'] ?? '').toString().toLowerCase();
    final urlStr = _nonEmptyOrNull(
      _firstNonEmpty([json['url'], json['link'], json['href'], json['animeUrl']]),
    );
    final inferredProvider = rawSource.contains('animesalt') ||
            (urlStr != null && urlStr.toLowerCase().contains('animesalt'))
        ? AnimeProvider.animesalt
        : (rawSource.contains('hianime') ? AnimeProvider.hianime : fallbackProvider);

    var titleStr = _firstNonEmpty([json['title'], json['name'], json['animeTitle'], json['jname']]);
    if (titleStr.startsWith('Image ') && titleStr.length > 6) {
      titleStr = titleStr.substring(6).trim();
    }

    final idStr = _firstNonEmpty([json['id'], json['subject_id'], json['slug'], json['animeId'], urlStr]);
    final slugStr = _firstNonEmpty([json['slug'], if (!idStr.contains('://')) idStr]);

    return AnimeItem(
      id: idStr,
      slug: slugStr.isNotEmpty ? slugStr : null,
      url: urlStr,
      title: titleStr,
      posterUrl: _firstNonEmpty([
        json['poster'],
        json['image'],
        json['thumbnail'],
        json['cover'],
        json['posterUrl'],
      ]),
      bannerUrl: _nonEmptyOrNull(_firstNonEmpty([
        json['banner'],
        json['bannerImage'],
        json['cover'],
        json['backdrop'],
      ])),
      provider: inferredProvider,
      type: _nonEmptyOrNull(_firstNonEmpty([json['media_type'], json['kind'], json['type']])),
      status: _nonEmptyOrNull(json['status']?.toString()),
      rating: _nonEmptyOrNull(json['rating']?.toString() ?? json['score']?.toString()),
      year: _nonEmptyOrNull(_firstNonEmpty([
        json['year'],
        json['seasonYear'],
        json['releaseYear'],
        json['releaseDate'],
      ])),
      episodeCount: epCount ?? _asInt(json['totalEpisodes']),
      subCount: subCount ?? _asInt(json['sub']),
      dubCount: dubCount ?? _asInt(json['dub']),
      synopsis: _nonEmptyOrNull(_firstNonEmpty([
        json['description'],
        json['synopsis'],
        json['overview'],
      ])),
      genres: genres,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (slug != null) 'slug': slug,
        if (url != null) 'url': url,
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
    this.url,
    this.isFiller = false,
  });

  final String id;
  final int number;
  final String? title;
  final String? url;
  final bool isFiller;

  String get displayTitle =>
      (title != null && title!.trim().isNotEmpty) ? title!.trim() : 'Episode $number';

  factory EpisodeItem.fromJson(Map<String, dynamic> json, int fallbackNumber) {
    final numVal = _asInt(json['number']) ??
        _asInt(json['episode']) ??
        _asInt(json['epNum']) ??
        fallbackNumber;
    final epUrl = _nonEmptyOrNull(_firstNonEmpty([json['url'], json['link'], json['href']]));
    return EpisodeItem(
      id: _firstNonEmpty([json['episodeId'], json['episode_id'], json['id'], epUrl, '$numVal']),
      number: numVal,
      title: _nonEmptyOrNull(_firstNonEmpty([json['title'], json['name']])),
      url: epUrl,
      isFiller: json['isFiller'] == true || json['filler'] == true,
    );
  }
}

class AnimeDetails {
  const AnimeDetails({
    required this.anime,
    required this.episodes,
    this.related = const [],
    this.seasons = const [],
  });

  final AnimeItem anime;
  final List<EpisodeItem> episodes;
  final List<AnimeItem> related;
  final List<AnimeItem> seasons;
}

/// Server entry matching AniSteam-2 `PlayerServer(id, name, type, embed)`.
class ServerEntry {
  const ServerEntry({
    required this.id,
    required this.name,
    required this.type,
    this.embed,
    this.headers = const {},
  });

  final String id;
  final String name;
  final String type;
  final String? embed;
  final Map<String, String> headers;

  String get category => type;

  bool get hasDirectEmbed =>
      embed != null && (embed!.startsWith('http://') || embed!.startsWith('https://'));

  factory ServerEntry.fromJson(Map<String, dynamic> json, {String fallbackType = 'unknown'}) {
    final rawHeaders = json['headers'];
    return ServerEntry(
      id: _firstNonEmpty([json['serverId'], json['id'], json['name']]),
      name: _firstNonEmpty([json['name'], json['serverName'], json['server'], 'Server']),
      type: _firstNonEmpty([json['type'], json['category'], json['language'], fallbackType])
          .toLowerCase(),
      embed: _nonEmptyOrNull(_firstNonEmpty([json['embed'], json['url'], json['link']])),
      headers: rawHeaders is Map<String, dynamic> ? HeaderValidator.sanitize(rawHeaders) : const {},
    );
  }

  Map<String, dynamic> toJson() => {
        'serverId': id,
        'name': name,
        'type': type,
        if (embed != null) 'embed': embed,
      };
}

enum StreamFormat { hls, dash, mp4, webm, unknown }

class PlaybackSource {
  const PlaybackSource({
    required this.url,
    required this.format,
    this.provider = 'direct',
    this.quality = 'Auto',
    this.isEmbed = false,
    this.headers = const {},
    this.subtitles = const [],
  });

  final String url;
  final StreamFormat format;
  final String provider;
  final String quality;
  final bool isEmbed;
  final Map<String, String> headers;
  final List<SubtitleTrack> subtitles;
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

class WatchlistEntry {
  const WatchlistEntry({
    required this.anime,
    required this.status,
    required this.updatedAtMillis,
  });

  final AnimeItem anime;
  final WatchStatus status;
  final int updatedAtMillis;

  factory WatchlistEntry.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('anime') && json['anime'] is Map) {
      return WatchlistEntry(
        anime: AnimeItem.fromJson(Map<String, dynamic>.from(json['anime'] as Map)),
        status: WatchStatus.fromId(json['status']?.toString()),
        updatedAtMillis: _asInt(json['updatedAtMillis']) ?? 0,
      );
    }
    return WatchlistEntry(
      anime: AnimeItem.fromJson(json),
      status: WatchStatus.planned,
      updatedAtMillis: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() => {
        'anime': anime.toJson(),
        'status': status.id,
        'updatedAtMillis': updatedAtMillis,
      };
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
  final raw = value.toString().trim();
  if (raw.isEmpty) return null;
  final direct = int.tryParse(raw);
  if (direct != null) return direct;
  final digitsOnly = raw.replaceAll(RegExp(r'[^0-9]'), '');
  return digitsOnly.isNotEmpty ? int.tryParse(digitsOnly) : null;
}

List<String> _parseStringList(dynamic value) {
  if (value == null) return const [];
  if (value is List) {
    return value
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
  final text = value.toString().trim();
  if (text.isEmpty) return const [];
  return text
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

String _firstNonEmpty(List<dynamic> candidates) {
  for (final c in candidates) {
    if (c == null) continue;
    final s = c.toString().trim();
    if (s.isNotEmpty) return s;
  }
  return '';
}

String? _nonEmptyOrNull(String? value) {
  if (value == null) return null;
  final clean = value.trim();
  return clean.isEmpty ? null : clean;
}
