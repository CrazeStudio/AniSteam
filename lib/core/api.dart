import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'abyss_player.dart';

const defaultApiBase = 'https://anisteam-api-theta.vercel.app';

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

  static bool isDirectUrl(String url) {
    final lower = url.toLowerCase();
    final clean = lower.split('?').first.split('#').first;
    return clean.endsWith('.mp4') || clean.endsWith('.m3u8') || clean.endsWith('.webm') ||
        clean.endsWith('.mkv') || lower.contains('.m3u8?') || lower.contains('.mp4?') || lower.contains('/hls/');
  }


  static String? _hiAnimeEpisodeId(String episodeUrl) {
    final uri = Uri.tryParse(episodeUrl);
    if (uri == null) return null;
    for (final key in ['ep', 'episodeId', 'episode_id', 'id']) {
      final value = uri.queryParameters[key]?.trim();
      if (value != null && RegExp(r'^\d+$').hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        final beforePrimary = out.length;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
            }
          }
        }
        // A field being present does not mean it contained a playable URL.
        // In particular, AnimeSalt's "source" field can be provider metadata;
        // treating it as a URL caused the parser to skip the real link/embed.
        if (out.length > beforePrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
        final match = RegExp(r'(?:episode-|/)(\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
        final match = RegExp(r'(?:episode-|/)(\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}).hasMatch(value)) return value;
    }
    final match = RegExp(r'(?:episode-|/)(\\d+)(?:/)?$').firstMatch(uri.path);
    return match?.group(1);
  }

  static List<Map<String, dynamic>> _serverEntries(dynamic payload) {
    dynamic node = payload;
    for (var depth = 0; depth < 8; depth++) {
      if (node is String) {
        try { node = jsonDecode(node); } catch (_) { return []; }
      }
      if (node is List) {
        final rows = <Map<String, dynamic>>[];
        for (final item in node) {
          if (item is Map) rows.add(Map<String, dynamic>.from(item));
          else if (item is List || item is String) rows.addAll(_serverEntries(item));
        }
        return rows;
      }
      if (node is! Map) return [];
      final map = Map<String, dynamic>.from(node);
      dynamic next;
      for (final key in ['servers', 'serverList', 'items', 'data', 'result', 'response']) {
        final value = map[key];
        if (value is List || value is Map || value is String) {
          next = value;
          break;
        }
      }
      if (next == null) return [];
      node = next;
    }
    return [];
  }

  static Future<List<StreamChoice>> streams(Anime episode) async {
    final provider = episode.source.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (provider.contains('animesalt')) {
      final raw = await get('/api/animesalt/streams', {'url': episode.url});
      final choices = _parseStreams(raw, 'AnimeSalt');
      if (choices.isNotEmpty) return _expandAbyssChoices(choices);
      throw Exception('No playable server was returned for this AnimeSalt episode. Response contained no recognized player URLs.');
    }
    if (!provider.contains('hianime')) {
      throw Exception('Unsupported episode provider: ${episode.source}. Expected HiAnime or AnimeSalt.');
    }

    final episodeId = _hiAnimeEpisodeId(episode.url);
    if (episodeId == null) {
      throw Exception('This HiAnime episode URL has no numeric episode ID: ${episode.url}');
    }
    final payload = await get('/api/episode/$episodeId/servers');
    final serverRows = _serverEntries(payload);
    final choices = <StreamChoice>[];
    final seen = <String>{};
    final sourceErrors = <String>[];

    for (final server in serverRows) {
      final serverId = (server['serverId'] ?? server['server_id'] ?? server['id'] ?? '').toString().trim();
      final serverName = (server['name'] ?? server['server'] ?? server['title'] ?? 'Server').toString();
      if (serverId.isEmpty) continue;

      // The AniSteam API already resolves approved public embed URLs in its
      // server-list response. Use that first; older deployments may omit it,
      // in which case fall back to the dedicated sources endpoint.
      var embed = (server['embed'] ?? server['url'] ?? server['link'] ?? '').toString().trim();
      var sourceType = (server['type'] ?? 'iframe').toString().toLowerCase();

      if (embed.isEmpty) {
        try {
          final sourcePayload = await get('/api/episode/sources', {'serverId': serverId});
          if (sourcePayload is Map) {
            final sourceData = sourcePayload['data'] ?? sourcePayload['result'] ?? sourcePayload;
            if (sourceData is Map) {
              embed = (sourceData['embed'] ?? sourceData['link'] ?? sourceData['url'] ?? '').toString().trim();
              sourceType = (sourceData['type'] ?? sourceType).toString().toLowerCase();
            }
          }
        } catch (error) {
          sourceErrors.add('$serverName: $error');
          continue;
        }
      }

      final parsedEmbed = Uri.tryParse(embed);
      if (parsedEmbed == null ||
          !{'http', 'https'}.contains(parsedEmbed.scheme) ||
          parsedEmbed.host.isEmpty ||
          !seen.add(parsedEmbed.toString())) {
        continue;
      }

      choices.add(StreamChoice(
        title: serverName,
        url: parsedEmbed.toString(),
        source: 'HiAnime',
        type: sourceType == 'direct' ? 'direct' : 'embed',
        language: (server['category'] ?? server['language'] ?? 'Default').toString(),
      ));
    }

    if (choices.isEmpty) {
      if (serverRows.isEmpty) {
        final total = payload is Map ? (payload['total'] ?? 'unknown').toString() : 'unknown';
        throw Exception('HiAnime returned no server entries for episode $episodeId (API total: $total). Refresh the episode list and try again.');
      }
      final detail = sourceErrors.isEmpty ? '' : ' First source error: ${sourceErrors.first}';
      throw Exception('HiAnime returned ${serverRows.length} server entries, but none contained a valid playable embed URL.$detail');
    }
    return _expandAbyssChoices(choices);
  }

  static Future<List<StreamChoice>> _expandAbyssChoices(List<StreamChoice> choices) async {
    final expanded = <StreamChoice>[];
    for (final choice in choices) {
      if (!AbyssPlayerResolver.supports(choice.url)) {
        expanded.add(choice);
        continue;
      }
      try {
        final qualities = await AbyssPlayerResolver.resolve(choice.url);
        for (final quality in qualities) {
          expanded.add(StreamChoice(
            title: choice.title,
            url: choice.url,
            source: choice.source,
            type: 'abyss',
            language: choice.language,
            abyssSource: quality,
          ));
        }
      } catch (_) {
        // Keep the original embedded option as a fallback if direct resolution fails.
        expanded.add(choice);
      }
    }
    return expanded;
  }

  static List<StreamChoice> _parseStreams(dynamic raw, String fallbackSource) {
    final out = <StreamChoice>[];
    final seen = <String>{};
    const excluded = {'poster', 'poster_image', 'image', 'thumbnail', 'thumbnail_image', 'cover', 'description'};
    const urlKeys = {
      'url', 'link', 'src', 'file', 'embed_url', 'embedurl', 'embed', 'stream_url',
      'streamurl', 'video_url', 'videourl', 'iframe', 'iframe_url', 'iframeurl',
      'player_url', 'playerurl', 'hls', 'm3u8', 'mp4', 'source', 'content_url',
    };
    final urlPattern = RegExp(r'''(?:https?:)?//[^\s"'<>\\]+''', caseSensitive: false);
    String textValue(dynamic value) => value == null ? '' : (value is String || value is num ? value.toString().trim() : '');
    String cleanUrl(String value) {
      var result = value.trim().replaceAll(r'\\/', '/')
          .replaceAll('&amp;', '&').replaceAll('&#38;', '&')
          .replaceAll('\\u0026', '&').replaceAll('\\u003d', '=');
      try { result = Uri.decodeComponent(result); } catch (_) {}
      if (result.startsWith('//')) result = 'https:$result';
      if (!result.startsWith('http://') && !result.startsWith('https://')) return '';
      final uri = Uri.tryParse(result);
      if (uri == null || uri.host.isEmpty) return '';
      return uri.toString();
    }

    void add(String rawUrl, String title, String type, String language) {
      final url = cleanUrl(rawUrl);
      if (url.isEmpty || !seen.add(url)) return;
      final normalizedType = type.toLowerCase();
      final direct = isDirectUrl(url) || normalizedType == 'direct' ||
          normalizedType == 'mp4' || normalizedType == 'hls' ||
          normalizedType == 'video' || normalizedType == 'application/x-mpegurl';
      out.add(StreamChoice(
        title: title.trim().isEmpty ? (direct ? 'Direct stream' : 'Web player ${out.length + 1}') : title.trim(),
        url: url, source: fallbackSource, type: direct ? 'direct' : 'embed',
        language: language.trim().isEmpty ? 'Default' : language.trim(),
      ));
    }

    void addFromText(String value, String title, String type, String language) {
      final cleaned = cleanUrl(value);
      if (cleaned.isNotEmpty) {
        add(cleaned, title, type, language);
        return;
      }
      // Providers may return iframe HTML or a URL embedded in a JSON string.
      for (final match in urlPattern.allMatches(value)) {
        final candidate = match.group(0) ?? '';
        final trimmed = candidate.replaceFirst(RegExp(r'[),;]+$'), '');
        add(trimmed, title, type, language);
      }
    }

    void walk(dynamic node, {String label = 'Server', String typeHint = 'embed',
        String languageHint = '', int depth = 0}) {
      if (depth > 12 || node == null) return;
      if (node is String) {
        final value = node.trim();
        if (value.startsWith('{') || value.startsWith('[')) {
          try {
            walk(jsonDecode(value), label: label, typeHint: typeHint,
                languageHint: languageHint, depth: depth + 1);
            return;
          } catch (_) {}
        }
        addFromText(value, label, typeHint, languageHint);
        return;
      }
      if (node is num) return;
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], label: label == 'Server' ? 'Server ${i + 1}' : label,
              typeHint: typeHint, languageHint: languageHint, depth: depth + 1);
        }
        return;
      }
      if (node is Map) {
        final map = Map<String, dynamic>.from(node);
        final title = ['server', 'name', 'label', 'title', 'quality']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => label);
        final type = ['format', 'type', 'mime', 'mime_type']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => typeHint);
        final language = ['language', 'category', 'lang']
            .map((key) => textValue(map[key])).firstWhere((x) => x.isNotEmpty, orElse: () => languageHint);

        var foundPrimary = false;
        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key)) continue;
          if (urlKeys.contains(key)) {
            final value = textValue(entry.value);
            if (value.isNotEmpty) {
              addFromText(value, title, key.contains('direct') ? 'direct' : type, language);
              foundPrimary = true;
            }
          }
        }
        if (foundPrimary) return;

        for (final entry in map.entries) {
          final key = entry.key.toLowerCase();
          if (excluded.contains(key) || {'name', 'title', 'label', 'quality', 'language', 'category', 'lang', 'type', 'format', 'mime', 'mime_type'}.contains(key)) continue;
          final child = entry.value;
          final looksLikeStreamContainer = key.contains('stream') || key.contains('player') ||
              key.contains('embed') || key.contains('server') || key.contains('source') ||
              key == 'results' || key == 'players' || key == 'data' || key == 'result';
          if (child is String) {
            if (looksLikeStreamContainer || child.contains('<iframe') || child.contains('http')) {
              addFromText(child, key.replaceAll('_', ' '), key.contains('direct') ? 'direct' : type, language);
            }
          } else if (child is List || child is Map) {
            walk(child, label: key.replaceAll('_', ' '),
                typeHint: key.contains('direct') ? 'direct' : type,
                languageHint: language, depth: depth + 1);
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
    this.abyssSource,
  });
  final String title;
  final String url;
  final String source;
  final String type;
  final String language;
  final AbyssVideoSource? abyssSource;
  bool get isAbyss => abyssSource != null;
  String get cacheKey => isAbyss
      ? '$url|${abyssSource!.label}|${abyssSource!.size}|${abyssSource!.resId}|${abyssSource!.subdomain}'
      : url;
  bool get isDirect => isAbyss || type == 'direct' || AniApi.isDirectUrl(url);

  bool get isShortLink {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return const {
      'bit.ly', 'tinyurl.com', 'tiny.one', 'cutt.ly', 't.co',
      'is.gd', 'rb.gy', 'shorturl.at', 'ouo.io', 'ouo.press',
    }.contains(host);
  }

  String get playbackKind => isAbyss
      ? 'AbyssPlayer · native streaming'
      : (isDirect ? 'Direct video' : (isShortLink ? 'Short-link web player' : 'Embedded web player'));
}