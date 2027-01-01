import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/anime_models.dart';
import '../utils/header_validator.dart';
import 'playback_quality_resolver.dart';
import 'provider_playback_resolver.dart';

/// Multi-stage stream extractor with nested iframe unwrapping and live verification.
class SmartStreamExtractor {
  const SmartStreamExtractor._();

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';

  static final RegExp _directMediaRegex = RegExp(
    r'''https?://[^\s"'<>\\]+\.(?:m3u8|mpd|mp4|webm)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  );

  static final RegExp _keyedMediaRegex = RegExp(
    r'''(?:file|src|source|hls|videoSource|stream_url)["']?\s*[:=]\s*["'](https?://[^"']+)["']''',
    caseSensitive: false,
  );

  static final RegExp _atobRegex = RegExp(
    r'''atob\(["']([A-Za-z0-9+/=]{16,})["']\)''',
    caseSensitive: false,
  );

  static final RegExp _iframeRegex = RegExp(
    r'''<iframe[^>]+(?:src|data-src)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );

  static const List<String> _adKeywords = [
    'google',
    'doubleclick',
    'analytics',
    'facebook',
    'twitter',
  ];

  static const List<String> _blockedExtensions = [
    '.js',
    '.mjs',
    '.css',
    '.json',
    '.html',
    '.htm',
    '.php',
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.svg',
    '.gif',
    '.woff',
    '.woff2',
    '.ttf',
  ];

  static const List<String> _blockedContentTypes = [
    'text/html',
    'javascript',
    'ecmascript',
    'text/css',
    'text/plain',
    'application/json',
    'image/',
    'xml',
  ];

  static const List<String> _allowedContentTypes = [
    'video/',
    'mpegurl',
    'dash+xml',
    'audio/',
    'octet-stream',
  ];

  static bool _hasBlockedExtension(String url) {
    final uri = Uri.tryParse(url);
    final path = (uri != null ? uri.path : url.split('?').first).toLowerCase();
    return _blockedExtensions.any(path.endsWith);
  }

  static bool _isLocalAbyssProxyUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    final isLoopback = host == '127.0.0.1' || host == 'localhost' || host == '::1';
    return isLoopback && uri.path.contains('/abyss/');
  }

  static Future<List<PlaybackSource>> extract(
    String rawUrl, {
    Map<String, String> headers = const {},
    int maxDepth = 3,
    http.Client? client,
  }) async {
    final trimmed = rawUrl.trim();
    final cleanUrl = trimmed.startsWith('//') ? 'https:$trimmed' : trimmed;
    if (cleanUrl.toLowerCase().contains('vidout')) return const [];
    if (cleanUrl.isEmpty) return const [];

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    final visited = <String>{};

    try {
      return await _extractRecursive(
        cleanUrl,
        headers: headers,
        depth: 0,
        maxDepth: maxDepth,
        visited: visited,
        client: httpClient,
      );
    } catch (_) {
      return const [];
    } finally {
      if (shouldClose) httpClient.close();
    }
  }

  static Future<List<PlaybackSource>> _extractRecursive(
    String currentUrl, {
    required Map<String, String> headers,
    required int depth,
    required int maxDepth,
    required Set<String> visited,
    required http.Client client,
  }) async {
    if (depth > maxDepth || !visited.add(currentUrl)) return const [];

    final uri = Uri.tryParse(currentUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const [];
    }

    final safeHeaders = HeaderValidator.sanitize(headers);

    // Stage 1: Existing quality resolver (handles Abyss, Ravok, direct URLs).
    try {
      final resolved = await PlaybackQualityResolver.resolveAllQualities(
        currentUrl,
        serverHeaders: safeHeaders,
        client: client,
      );
      final nonEmbed = resolved
          .where((src) =>
              !src.isEmbed &&
              src.url.isNotEmpty &&
              !_hasBlockedExtension(src.url))
          .toList();
      if (nonEmbed.isNotEmpty) {
        if (_isLocalAbyssProxyUrl(nonEmbed.first.url)) {
          return nonEmbed;
        }
        final verified = await _verifyStream(
          nonEmbed.first.url,
          headers: nonEmbed.first.headers,
          client: client,
        );
        if (verified) return nonEmbed;
      }
    } catch (_) {}

    // Stage 2 & 3: Fetch embed HTML and scan for direct media URLs.
    final origin = '${uri.scheme}://${uri.host}';
    final pageHeaders = HeaderValidator.sanitize({
      'User-Agent': _ua,
      'Referer': currentUrl,
      'Origin': origin,
      ...safeHeaders,
    });

    String html = '';
    try {
      final resp = await client
          .get(uri, headers: pageHeaders)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode < 200 || resp.statusCode >= 400) {
        return const [];
      }
      html = _unescape(utf8.decode(resp.bodyBytes, allowMalformed: true));
    } catch (_) {
      return const [];
    }

    if (html.isEmpty) return const [];

    final streamHeaders = HeaderValidator.sanitize({
      'User-Agent': _ua,
      'Referer': currentUrl,
      'Origin': origin,
    });

    final candidates = _extractCandidates(html);
    var checked = 0;
    for (final candidate in candidates) {
      if (checked >= 4) break;
      checked++;

      final live = await _verifyStream(
        candidate,
        headers: streamHeaders,
        client: client,
      );
      if (!live) continue;

      final lower = candidate.toLowerCase();
      if (lower.contains('.m3u8')) {
        return PlaybackQualityResolver.parseHlsQualities(
          candidate,
          provider: 'SmartExtract',
          headers: streamHeaders,
          client: client,
        );
      }

      return [
        PlaybackSource(
          url: candidate,
          format: ProviderPlaybackResolver.detectFormat(candidate),
          provider: 'SmartExtract',
          quality: 'Auto',
          headers: streamHeaders,
        ),
      ];
    }

    // Recurse into nested iframes if no verified direct stream was found.
    if (depth < maxDepth) {
      final iframes = _extractIframeUrls(html, uri);
      var followed = 0;
      for (final iframeUrl in iframes) {
        if (followed >= 2) break;
        if (visited.contains(iframeUrl)) continue;
        followed++;

        final nested = await _extractRecursive(
          iframeUrl,
          headers: {
            'User-Agent': _ua,
            'Referer': currentUrl,
            'Origin': origin,
          },
          depth: depth + 1,
          maxDepth: maxDepth,
          visited: visited,
          client: client,
        );
        if (nested.isNotEmpty) return nested;
      }
    }

    return const [];
  }

  static Future<bool> _verifyStream(
    String url, {
    required Map<String, String> headers,
    required http.Client client,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }

    final pathLower = uri.path.toLowerCase();
    if (_blockedExtensions.any(pathLower.endsWith)) {
      return false;
    }
    final isM3u8Path = pathLower.endsWith('.m3u8');

    final reqHeaders = HeaderValidator.sanitize({
      'User-Agent': _ua,
      ...headers,
    });

    if (!isM3u8Path) {
      try {
        final headResp = await client
            .head(uri, headers: reqHeaders)
            .timeout(const Duration(seconds: 4));
        if (headResp.statusCode < 200 || headResp.statusCode >= 400) {
          return false;
        }
        final contentType =
            (headResp.headers['content-type'] ?? '').toLowerCase();
        if (_blockedContentTypes.any(contentType.contains)) {
          return false;
        }
        if (!contentType.contains('mpegurl') &&
            _allowedContentTypes.any(contentType.contains)) {
          return true;
        }
      } catch (_) {}
    }

    try {
      final getResp = await client
          .get(
            uri,
            headers: HeaderValidator.sanitize({
              ...reqHeaders,
              'Range': 'bytes=0-1023',
            }),
          )
          .timeout(const Duration(seconds: 4));
      if (getResp.statusCode < 200 || getResp.statusCode >= 400) {
        return false;
      }
      final contentType =
          (getResp.headers['content-type'] ?? '').toLowerCase();
      if (_blockedContentTypes.any(contentType.contains)) {
        return false;
      }
      final isM3u8 = isM3u8Path || contentType.contains('mpegurl');
      if (isM3u8) {
        final bodyStart = utf8
            .decode(getResp.bodyBytes, allowMalformed: true)
            .trimLeft();
        return bodyStart.startsWith('#EXTM3U');
      }
      return _allowedContentTypes.any(contentType.contains);
    } catch (_) {
      return false;
    }
  }

  static String _unescape(String html) {
    return html
        .replaceAll(r'\/', '/')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  static List<String> _extractCandidates(String html) {
    final seen = <String>{};
    final results = <String>[];

    void addCandidate(String raw) {
      final trimmed = raw.trim();
      if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
        return;
      }
      if (_hasBlockedExtension(trimmed)) return;
      if (seen.add(trimmed)) results.add(trimmed);
    }

    for (final m in _directMediaRegex.allMatches(html)) {
      final val = m.group(0);
      if (val != null) addCandidate(val);
    }

    for (final m in _keyedMediaRegex.allMatches(html)) {
      final val = m.group(1);
      if (val != null) addCandidate(val);
    }

    for (final m in _atobRegex.allMatches(html)) {
      final encoded = m.group(1);
      if (encoded == null) continue;
      try {
        final decoded = utf8.decode(base64Decode(encoded)).trim();
        if ((decoded.startsWith('http://') || decoded.startsWith('https://')) &&
            _directMediaRegex.hasMatch(decoded)) {
          addCandidate(decoded);
        }
      } catch (_) {}
    }

    return results;
  }

  static List<String> _extractIframeUrls(String html, Uri baseUri) {
    final seen = <String>{};
    final urls = <String>[];

    for (final m in _iframeRegex.allMatches(html)) {
      final raw = m.group(1)?.trim() ?? '';
      if (raw.isEmpty) continue;
      Uri resolved;
      try {
        resolved = baseUri.resolve(raw);
      } catch (_) {
        continue;
      }
      if (resolved.scheme != 'https') continue;
      final full = resolved.toString();
      final lower = full.toLowerCase();
      if (_adKeywords.any(lower.contains)) continue;
      if (seen.add(full)) urls.add(full);
    }

    return urls;
  }
}
