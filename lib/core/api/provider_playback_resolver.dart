import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/anime_models.dart';
import '../utils/header_validator.dart';

/// Mirrors `CrazeStudio/AniSteam-2` `ProviderPlaybackResolver.kt`.
class ProviderPlaybackResolver {
  const ProviderPlaybackResolver._();

  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';

  static const List<String> _abyssHosts = [
    'abysscdn.com',
    'www.abysscdn.com',
    'playhydrax.com',
    'www.playhydrax.com',
    'zplayer.io',
    'www.zplayer.io',
    'short.ink',
    'www.short.ink',
    'player.abyssplayer.com',
  ];

  static bool isRavokHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'ravok.buzz' || host.endsWith('.ravok.buzz');
  }

  static bool isAbyssHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return _abyssHosts.contains(host);
  }

  static StreamFormat detectFormat(String url, {String? mimeType}) {
    final lowerMime = (mimeType ?? '').toLowerCase();
    if (lowerMime.contains('mpegurl') || lowerMime.contains('hls')) return StreamFormat.hls;
    if (lowerMime.contains('dash+xml') || lowerMime.contains('mpd')) return StreamFormat.dash;
    if (lowerMime.contains('webm')) return StreamFormat.webm;
    if (lowerMime.contains('mp4')) return StreamFormat.mp4;

    final lowerPath = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (lowerPath.endsWith('.m3u8')) return StreamFormat.hls;
    if (lowerPath.endsWith('.mpd')) return StreamFormat.dash;
    if (lowerPath.endsWith('.webm')) return StreamFormat.webm;
    if (lowerPath.endsWith('.mp4') || lowerPath.endsWith('.m4v') || lowerPath.endsWith('.mov')) {
      return StreamFormat.mp4;
    }
    return StreamFormat.unknown;
  }

  static bool isDirectMedia(String url) => detectFormat(url) != StreamFormat.unknown;

  /// Resolves a player/embed URL into a playback-ready [PlaybackSource].
  static Future<PlaybackSource> resolveUrl(
    String rawUrl, {
    Map<String, String> serverHeaders = const {},
    http.Client? client,
  }) async {
    final cleanUrl = rawUrl.trim();
    final safeServerHeaders = HeaderValidator.sanitize(serverHeaders);

    if (isDirectMedia(cleanUrl)) {
      return PlaybackSource(
        url: cleanUrl,
        format: detectFormat(cleanUrl),
        provider: 'direct',
        headers: safeServerHeaders,
      );
    }

    if (isRavokHost(cleanUrl)) {
      final resolved = await _resolveRavok(cleanUrl, client: client);
      if (resolved != null) return resolved;
      return PlaybackSource(
        url: cleanUrl,
        format: StreamFormat.unknown,
        provider: 'Ravok',
        isEmbed: true,
        headers: safeServerHeaders,
      );
    }

    if (isAbyssHost(cleanUrl)) {
      return PlaybackSource(
        url: cleanUrl,
        format: StreamFormat.unknown,
        provider: 'Abyss',
        isEmbed: true,
        headers: safeServerHeaders,
      );
    }

    return PlaybackSource(
      url: cleanUrl,
      format: StreamFormat.unknown,
      provider: 'embed',
      isEmbed: true,
      headers: safeServerHeaders,
    );
  }

  /// Resolves Ravok player pages via `POST /player/index.php?data=<videoId>&do=getVideo`.
  static Future<PlaybackSource?> _resolveRavok(String pageUrl, {http.Client? client}) async {
    final uri = Uri.tryParse(pageUrl);
    if (uri == null) return null;

    final videoId = uri.queryParameters['v'] ??
        uri.queryParameters['id'] ??
        (uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '');
    if (videoId.isEmpty) return null;

    final origin = '${uri.scheme}://${uri.host}';
    final postUri = Uri.parse('$origin/player/index.php?data=$videoId&do=getVideo');
    final httpClient = client ?? http.Client();
    final shouldClose = client == null;

    try {
      final resp = await httpClient
          .post(
            postUri,
            headers: HeaderValidator.sanitize({
              'User-Agent': _defaultUserAgent,
              'Accept': 'application/json, text/javascript, */*; q=0.01',
              'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
              'Referer': pageUrl,
              'Origin': origin,
              'X-Requested-With': 'XMLHttpRequest',
            }),
            body: {'hash': videoId, 'r': pageUrl},
          )
          .timeout(const Duration(seconds: 12));

      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return null;

      final videoSource = (decoded['videoSource'] ?? '').toString().trim();
      if (videoSource.isEmpty) return null;

      final absolute = uri.resolve(videoSource).toString();
      return PlaybackSource(
        url: absolute,
        format: decoded['hls'] == true ? StreamFormat.hls : detectFormat(absolute),
        provider: 'Ravok',
        headers: HeaderValidator.sanitize({
          'User-Agent': _defaultUserAgent,
          'Referer': pageUrl,
          'Origin': origin,
        }),
      );
    } catch (_) {
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }
}
