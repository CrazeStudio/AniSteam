import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const defaultApiBase = 'https://anisteam-api-sooty.vercel.app';

class Anime {
  const Anime({
    required this.title,
    required this.url,
    this.image = '',
    this.description = '',
    this.source = 'ToonStream',
    this.seriesTitle = '',
  });
  final String title, url, image, description, source, seriesTitle;

  factory Anime.fromMap(Map<String, dynamic> m, {String fallbackSource = 'ToonStream'}) {
    String read(List<String> keys) {
      for (final k in keys) {
        final v = m[k];
        if (v is String && v.trim().isNotEmpty) return v.trim();
        if (v is num) return v.toString();
      }
      return '';
    }

    final url = read(['url', 'link', 'href', 'animeUrl', 'episodeUrl', 'watchUrl', 'targetUrl', 'slug']);
    final declaredSource = read(['source', 'provider']);
    final inferred = declaredSource.isNotEmpty
        ? declaredSource
        : (url.toLowerCase().contains('hianime')
            ? 'HiAnime'
            : (url.toLowerCase().contains('animesalt') ? 'AnimeSalt' : fallbackSource));
    final title = read(['title', 'name', 'animeTitle', 'englishTitle', 'episodeTitle']);
    return Anime(
      title: title.isEmpty ? 'Untitled' : title,
      url: url,
      image: read(['image', 'poster', 'posterUrl', 'thumbnail', 'cover', 'img', 'imageUrl', 'poster_url']),
      description: read(['description', 'synopsis', 'overview', 'summary']),
      source: inferred,
      seriesTitle: read(['seriesTitle', 'series_title']),
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'image': image,
        'description': description,
        'source': source,
        'seriesTitle': seriesTitle,
      };

  factory Anime.fromJson(Map<String, dynamic> m) => Anime(
        title: (m['title'] ?? 'Untitled').toString(),
        url: (m['url'] ?? '').toString(),
        image: (m['image'] ?? '').toString(),
        description: (m['description'] ?? '').toString(),
        source: (m['source'] ?? 'ToonStream').toString(),
        seriesTitle: (m['seriesTitle'] ?? m['series_title'] ?? '').toString(),
      );
}

class AniApi {
  static Future<String> baseUrl() async => defaultApiBase;

  static Future<dynamic> get(String path, [Map<String, String>? query]) async {
    final base = await baseUrl();
    final parsedBase = Uri.tryParse(base);
    if (parsedBase == null || parsedBase.host.isEmpty ||
        !['https', 'http'].contains(parsedBase.scheme)) {
      throw Exception('AniSteam service configuration is invalid.');
    }
    final uri = Uri.parse('$base$path').replace(queryParameters: query);
    final response = await http.get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 25));
    dynamic payload;
    try {
      payload = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw Exception('AniSteam API returned invalid JSON (HTTP ${response.statusCode}).');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = payload is Map
          ? ((payload['error'] is Map ? payload['error']['message'] : payload['message']) ?? 'Request failed').toString()
          : 'Request failed';
      throw Exception('HTTP ${response.statusCode}: $message');
    }
    if (payload is Map && payload['success'] == false) {
      final error = payload['error'];
      throw Exception(error is Map ? (error['message'] ?? 'API request failed').toString() : 'API request failed');
    }
    return payload;
  }

  static List<Map<String, dynamic>> maps(dynamic value, [int depth = 0]) {
    if (depth > 8) return [];
    if (value is List) return value.whereType<Map>().map((x) => Map<String, dynamic>.from(x)).toList();
    if (value is Map) {
      final m = Map<String, dynamic>.from(value);
      for (final key in ['results', 'episodes', 'items', 'anime', 'streams', 'servers', 'data', 'result', 'seasons']) {
        if (m.containsKey(key)) {
          final found = maps(m[key], depth + 1);
          if (found.isNotEmpty) return found;
        }
      }
      for (final v in m.values) {
        final found = maps(v, depth + 1);
        if (found.isNotEmpty) return found;
      }
    }
    return [];
  }

  static List<Anime> parse(dynamic data, {String source = 'HiAnime'}) {
    final seen = <String>{};
    return maps(data).map((m) => Anime.fromMap(m, fallbackSource: source))
        .where((a) => a.url.startsWith('http') && seen.add(a.url)).toList();
  }

  static const String _catalogueCacheKey = 'anisteam_catalogue_cache_v2';
  static const List<String> _featuredQueries = ['Naruto', 'One Piece', 'Demon Slayer'];

  static Future<List<Anime>> cachedCatalogue([String mode = 'COMBINED']) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_catalogueCacheKey:$mode');
      if (raw == null) return [];
      return (jsonDecode(raw) as List).whereType<Map>()
          .map((item) => Anime.fromJson(Map<String, dynamic>.from(item)))
          .where((item) => item.url.startsWith('http')).toList();
    } catch (_) {
      return [];
    }
  }

  /// The new API has search endpoints rather than a global catalogue endpoint.
  static Future<List<Anime>> catalogue([String mode = 'COMBINED']) async {
    final cached = await cachedCatalogue(mode);
    try {
      final batches = await Future.wait(_featuredQueries.map((query) => search(query, mode)));
      final unique = <String, Anime>{};
      for (final batch in batches) {
        for (final anime in batch) {
          unique.putIfAbsent(anime.url, () => anime);
        }
      }
      final fresh = unique.values.toList();
      if (fresh.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('$_catalogueCacheKey:$mode', jsonEncode(fresh.take(100).map((a) => a.toJson()).toList()));
        return fresh;
      }
      if (cached.isNotEmpty) return cached;
      throw Exception('The providers returned no featured titles.');
    } catch (_) {
      if (cached.isNotEmpty) return cached;
      rethrow;
    }
  }

  static Future<List<Anime>> search(String query, String mode) async {
    final collected = <Anime>[];
    final failures = <Object>[];
    final tasks = <Future<void>>[];
    if (mode == 'COMBINED' || mode == 'HIANIME') {
      tasks.add(() async {
        try {
          collected.addAll(parse(await get('/api/search', {'q': query, 'page': '1'}), source: 'HiAnime'));
        } catch (error) { failures.add(error); }
      }());
    }
    if (mode == 'COMBINED' || mode == 'ANIMESALT') {
      tasks.add(() async {
        try {
          collected.addAll(parse(await get('/api/animesalt/search', {'q': query, 'page': '1'}), source: 'AnimeSalt'));
        } catch (error) { failures.add(error); }
      }());
    }
    if (tasks.isEmpty) throw Exception('Select a supported anime provider in Settings.');
    await Future.wait(tasks);
    final unique = <String, Anime>{};
    for (final anime in collected) {
      final key = '${anime.title.toLowerCase().trim()}|${anime.source.toLowerCase()}';
      if (key.isNotEmpty) unique.putIfAbsent(key, () => anime);
    }
    if (unique.isEmpty) {
      if (failures.isNotEmpty) throw Exception(failures.first.toString().replaceFirst('Exception: ', ''));
      throw Exception('No results found for "$query" from the selected providers.');
    }
    return unique.values.toList();
  }

  static String _slug(Anime anime) {
    final uri = Uri.tryParse(anime.url);
    if (uri == null || uri.pathSegments.isEmpty) throw Exception('This HiAnime title has no valid slug.');
    return uri.pathSegments.last;
  }

  static Future<dynamic> details(Anime anime) {
    if (anime.source.toLowerCase().contains('animesalt')) {
      return get('/api/animesalt/details', {'url': anime.url});
    }
    return get('/api/anime/${Uri.encodeComponent(_slug(anime))}');
  }

  static Future<List<Anime>> episodes(Anime anime) async {
    if (anime.source.toLowerCase().contains('animesalt')) {
      final payload = await get('/api/animesalt/episodes', {'url': anime.url});
      final rows = maps(payload);
      return rows.where((row) => (row['url'] ?? row['link'] ?? '').toString().startsWith('http'))
          .map((row) => Anime(
                title: (row['title'] ?? "Episode ${row['number'] ?? ''}").toString(),
                url: (row['url'] ?? row['link']).toString(),
                image: (row['image'] ?? anime.image).toString(),
                source: 'AnimeSalt',
              )).toList();
    }

    final detail = await details(anime);
    if (detail is! Map || detail['id'] == null) throw Exception('HiAnime did not return an anime ID.');
    final animeId = detail['id'].toString();
    final slug = (detail['slug'] ?? _slug(anime)).toString();
    final payload = await get('/api/anime/${Uri.encodeComponent(animeId)}/episodes');
    final rows = maps(payload);
    final host = Uri.tryParse(anime.url)?.host;
    return rows.map((row) {
      final episodeId = (row['episodeId'] ?? row['id'] ?? '').toString();
      final number = (row['number'] ?? '').toString();
      final title = (row['title'] ?? (number.isNotEmpty ? 'Episode $number' : 'Episode')).toString();
      final uri = Uri.https(host == null || host.isEmpty ? 'hianime.at' : host,
          '/watch/$slug', {'ep': episodeId, 'animeId': animeId});
      return Anime(title: title, url: uri.toString(), image: anime.image, source: 'HiAnime');
    }).where((item) => Uri.tryParse(item.url)?.queryParameters['ep']?.isNotEmpty == true).toList();
  }

  static const Set<String> preferredPlayerHosts = {'ravok.buzz', 'abyss.to'};

  static bool isPreferredPlayerUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase().replaceFirst(RegExp(r'\\.
    final lower = url.toLowerCase();
    final clean = lower.split('?').first.split('#').first;
    return clean.endsWith('.mp4') || clean.endsWith('.m3u8') || clean.endsWith('.webm') ||
        clean.endsWith('.mkv') || lower.contains('.m3u8?') || lower.contains('.mp4?') || lower.contains('/hls/');
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    if (episode.source.toLowerCase().contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return choices;
      throw Exception('AnimeSalt did not expose any approved player servers for this episode.');
    }

    final uri = Uri.tryParse(episode.url);
    final episodeId = uri?.queryParameters['ep'];
    if (episodeId == null || !RegExp(r'^\d+$').hasMatch(episodeId)) {
      throw Exception('This HiAnime episode is missing its episode ID. Reopen the series and select the episode again.');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = maps(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['id'] ?? '').toString();
      final serverName = (server['name'] ?? server['server'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;
      try {
        final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
        if (sourcePayload is! Map) continue;
        final embed = (sourcePayload['embed'] ?? '').toString();
        if ((!embed.startsWith('https://') && !embed.startsWith('http://')) || !isPreferredPlayerUrl(embed) || !seen.add(embed)) continue;
        choices.add(StreamChoice(
          title: serverName,
          url: embed,
          source: 'HiAnime',
          type: (sourcePayload['type'] ?? 'iframe').toString().toLowerCase() == 'direct' ? 'direct' : 'embed',
          language: (server['type'] ?? server['category'] ?? 'Default').toString(),
        ));
      } catch (_) {
        // Skip a failed server and continue loading the remaining approved servers.
      }
    }
    if (choices.isEmpty) throw Exception('HiAnime returned no Ravok or Abyss player for this episode.');
    return choices;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = ['url', 'link', 'src', 'file', 'embed_url', 'embed', 'stream_url', 'streamUrl'];
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    bool isWebUrl(String value) => value.startsWith('https://') || value.startsWith('http://');

    void add(String url, String title, String type, String language) {
      if (!isWebUrl(url) || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' || normalizedType == 'mp4' || normalizedType == 'hls';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed', String contextKey = '', int depth = 0}) {
      if (depth > 10 || node == null) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, contextKey: contextKey, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        String url = '';
        for (final key in urlKeys) {
          final candidate = textValue(map[key]);
          if (isWebUrl(candidate)) { url = candidate; break; }
        }
        if (url.isNotEmpty) {
          final title = [textValue(map['server']), textValue(map['name']), textValue(map['label']),
            textValue(map['title']), textValue(map['quality'])].firstWhere((x) => x.isNotEmpty, orElse: () => label);
          final type = textValue(map['format']).isNotEmpty ? textValue(map['format'])
              : (textValue(map['type']).isNotEmpty ? textValue(map['type']) : typeHint);
          final language = textValue(map['language']).isNotEmpty ? textValue(map['language'])
              : (textValue(map['category']).isNotEmpty ? textValue(map['category']) : textValue(map['lang']));
          add(url, title, type, language);
          return;
        }
        for (final entry in map.entries) {
          final key = entry.key.toString();
          final lowerKey = key.toLowerCase();
          if (excluded.contains(lowerKey)) continue;
          final looksLikeStreamContainer = lowerKey.contains('stream') || lowerKey.contains('player') ||
              lowerKey.contains('embed') || lowerKey.contains('server') || lowerKey == 'results' ||
              lowerKey == 'players' || lowerKey == 'data' || lowerKey == 'result';
          final nextType = lowerKey.contains('direct') ? 'direct' : typeHint;
          final child = entry.value;
          if (child is String && isWebUrl(child.trim())) {
            if (looksLikeStreamContainer) add(child.trim(), key, nextType, '');
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '), typeHint: nextType,
                contextKey: lowerKey, depth: depth + 1);
          }
        }
      }
    }

    walk(raw);
    out.sort((a, b) => (b.isDirect ? 1 : 0).compareTo(a.isDirect ? 1 : 0));
    return out;
  }
}

class StreamChoice {
  const StreamChoice({
    required this.title,
    required this.url,
    this.source = 'AniSteam',
    this.type = 'embed',
    this.language = 'Default',
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  bool get isDirect => type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind =>
      isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player');
}), '') ?? '';
    return preferredPlayerHosts.any((allowed) => host == allowed || host.endsWith('.$allowed'));
  }

  static bool isDirectUrl(String url) {
    final lower = url.toLowerCase();
    final clean = lower.split('?').first.split('#').first;
    return clean.endsWith('.mp4') || clean.endsWith('.m3u8') || clean.endsWith('.webm') ||
        clean.endsWith('.mkv') || lower.contains('.m3u8?') || lower.contains('.mp4?') || lower.contains('/hls/');
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    if (episode.source.toLowerCase().contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return choices;
      throw Exception('AnimeSalt did not expose any approved player servers for this episode.');
    }

    final uri = Uri.tryParse(episode.url);
    final episodeId = uri?.queryParameters['ep'];
    if (episodeId == null || !RegExp(r'^\d+$').hasMatch(episodeId)) {
      throw Exception('This HiAnime episode is missing its episode ID. Reopen the series and select the episode again.');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = maps(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['id'] ?? '').toString();
      final serverName = (server['name'] ?? server['server'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;
      try {
        final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
        if (sourcePayload is! Map) continue;
        final embed = (sourcePayload['embed'] ?? '').toString();
        if ((!embed.startsWith('https://') && !embed.startsWith('http://')) || !seen.add(embed)) continue;
        choices.add(StreamChoice(
          title: serverName,
          url: embed,
          source: 'HiAnime',
          type: (sourcePayload['type'] ?? 'iframe').toString().toLowerCase() == 'direct' ? 'direct' : 'embed',
          language: (server['type'] ?? server['category'] ?? 'Default').toString(),
        ));
      } catch (_) {
        // Skip a failed server and continue loading the remaining approved servers.
      }
    }
    if (choices.isEmpty) throw Exception('HiAnime returned no playable servers for this episode.');
    return choices;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = ['url', 'link', 'src', 'file', 'embed_url', 'embed', 'stream_url', 'streamUrl'];
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    bool isWebUrl(String value) => value.startsWith('https://') || value.startsWith('http://');

    void add(String url, String title, String type, String language) {
      if (!isWebUrl(url) || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' || normalizedType == 'mp4' || normalizedType == 'hls';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed', String contextKey = '', int depth = 0}) {
      if (depth > 10 || node == null) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, contextKey: contextKey, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        String url = '';
        for (final key in urlKeys) {
          final candidate = textValue(map[key]);
          if (isWebUrl(candidate)) { url = candidate; break; }
        }
        if (url.isNotEmpty) {
          final title = [textValue(map['server']), textValue(map['name']), textValue(map['label']),
            textValue(map['title']), textValue(map['quality'])].firstWhere((x) => x.isNotEmpty, orElse: () => label);
          final type = textValue(map['format']).isNotEmpty ? textValue(map['format'])
              : (textValue(map['type']).isNotEmpty ? textValue(map['type']) : typeHint);
          final language = textValue(map['language']).isNotEmpty ? textValue(map['language'])
              : (textValue(map['category']).isNotEmpty ? textValue(map['category']) : textValue(map['lang']));
          add(url, title, type, language);
          return;
        }
        for (final entry in map.entries) {
          final key = entry.key.toString();
          final lowerKey = key.toLowerCase();
          if (excluded.contains(lowerKey)) continue;
          final looksLikeStreamContainer = lowerKey.contains('stream') || lowerKey.contains('player') ||
              lowerKey.contains('embed') || lowerKey.contains('server') || lowerKey == 'results' ||
              lowerKey == 'players' || lowerKey == 'data' || lowerKey == 'result';
          final nextType = lowerKey.contains('direct') ? 'direct' : typeHint;
          final child = entry.value;
          if (child is String && isWebUrl(child.trim())) {
            if (looksLikeStreamContainer) add(child.trim(), key, nextType, '');
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '), typeHint: nextType,
                contextKey: lowerKey, depth: depth + 1);
          }
        }
      }
    }

    walk(raw);
    out.sort((a, b) => (b.isDirect ? 1 : 0).compareTo(a.isDirect ? 1 : 0));
    return out;
  }
}

class StreamChoice {
  const StreamChoice({
    required this.title,
    required this.url,
    this.source = 'AniSteam',
    this.type = 'embed',
    this.language = 'Default',
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  bool get isDirect => type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind =>
      isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player');
}