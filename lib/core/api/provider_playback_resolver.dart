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

  static bool isCapturableProviderMediaUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'https' && scheme != 'http') || uri.host.isEmpty) return false;
    final path = uri.path.toLowerCase();
    return const ['.m3u8', '.mpd', '.mp4', '.m4v', '.webm'].any(path.endsWith);
  }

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

    final probedFormat = await _probeMediaType(
      cleanUrl,
      safeServerHeaders,
      client: client,
    );
    if (probedFormat != null) {
      return PlaybackSource(
        url: cleanUrl,
        format: probedFormat,
        provider: 'direct',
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

  static Future<StreamFormat?> _probeMediaType(
    String rawUrl,
    Map<String, String> headers, {
    http.Client? client,
  }) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      final response = await httpClient.head(
        uri,
        headers: HeaderValidator.sanitize({
          'User-Agent': _defaultUserAgent,
          'Accept': headers['Accept'] ?? '*/*',
          ...headers,
        }),
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final mime = (response.headers['content-type'] ?? '')
          .split(';')
          .first
          .trim()
          .toLowerCase();
      if (mime.contains('mpegurl')) return StreamFormat.hls;
      if (mime.contains('dash+xml')) return StreamFormat.dash;
      if (mime == 'video/mp4' || mime == 'application/mp4') return StreamFormat.mp4;
      if (mime == 'video/webm') return StreamFormat.webm;
      return null;
    } catch (_) {
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }

  /// Resolves Ravok player pages via `POST /player/index.php?data=<videoId>&do=getVideo`.
  /// Resolves Ravok using the same page → cookie → getVideo flow as AniSteam-2.
  static Future<PlaybackSource?> _resolveRavok(String pageUrl, {http.Client? client}) async {
    final uri = Uri.tryParse(pageUrl);
    if (uri == null || !isRavokHost(pageUrl)) return null;

    final videoId = uri.queryParameters['data'] ??
        RegExp(r'/video/([A-Za-z0-9_-]{8,128})/?')
            .firstMatch(uri.path)
            ?.group(1) ??
        uri.queryParameters['v'] ??
        uri.queryParameters['id'];
    if (videoId == null || !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(videoId)) {
      return null;
    }

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      // Ravok's endpoint may depend on cookies and the canonical page URL.
      final pageResponse = await httpClient.get(
        uri,
        headers: HeaderValidator.sanitize({
          'User-Agent': _defaultUserAgent,
          'Accept': 'text/html,application/xhtml+xml,application/json,*/*',
        }),
      ).timeout(const Duration(seconds: 12));
      if (pageResponse.statusCode < 200 || pageResponse.statusCode >= 300) {
        return null;
      }

      final finalPageUri = pageResponse.request?.url ?? uri;
      if (finalPageUri.scheme != 'https' || !isRavokHost(finalPageUri.toString())) {
        return null;
      }
      final finalPage = finalPageUri.toString();
      final origin = '${finalPageUri.scheme}://${finalPageUri.host}';

      final cookies = <String>[];
      final setCookie = pageResponse.headers['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty) {
        for (final part in setCookie.split(RegExp(r',(?=\s*[^;,=\s]+=)'))) {
          final pair = part.trim().split(';').first.trim();
          if (pair.contains('=')) cookies.add(pair);
        }
      }

      final endpoint = finalPageUri.replace(
        path: '/player/index.php',
        queryParameters: {'data': videoId, 'do': 'getVideo'},
        fragment: '',
      );
      final requestHeaders = <String, String>{
        'User-Agent': _defaultUserAgent,
        'Accept': 'application/json, text/javascript, */*; q=0.01',
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'Referer': finalPage,
        'Origin': origin,
        'X-Requested-With': 'XMLHttpRequest',
        if (cookies.isNotEmpty) 'Cookie': cookies.join('; '),
      };

      final response = await httpClient.post(
        endpoint,
        headers: HeaderValidator.sanitize(requestHeaders),
        body: {'hash': videoId, 'r': finalPage},
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final videoSource = (decoded['videoSource'] ?? '').toString().trim();
      if (videoSource.isEmpty) return null;

      final mediaUri = finalPageUri.resolve(videoSource);
      if (mediaUri.scheme != 'https' || mediaUri.host.isEmpty) return null;
      final mime = decoded['hls'] == true
          ? StreamFormat.hls
          : detectFormat(mediaUri.toString());
      if (mime == StreamFormat.unknown) return null;

      return PlaybackSource(
        url: mediaUri.toString(),
        format: mime,
        provider: 'Ravok',
        headers: HeaderValidator.sanitize({
          'User-Agent': _defaultUserAgent,
          'Referer': finalPage,
          'Origin': origin,
          if (cookies.isNotEmpty) 'Cookie': cookies.join('; '),
        }),
      );
    } catch (_) {
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }
}
