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

  static Future<List<PlaybackSource>> extract(
    String rawUrl, {
    Map<String, String> headers = const {},
    int maxDepth = 3,
    http.Client? client,
  }) async {
    final cleanUrl = rawUrl.trim();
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
      final nonEmbed =
          resolved.where((src) => !src.isEmbed && src.url.isNotEmpty).toList();
      if (nonEmbed.isNotEmpty) {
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

    final reqHeaders = HeaderValidator.sanitize({
      'User-Agent': _ua,
      ...headers,
    });

    try {
      final headResp = await client
          .head(uri, headers: reqHeaders)
          .timeout(const Duration(seconds: 4));
      final headType = (headResp.headers['content-type'] ?? '').toLowerCase();
      if (headResp.statusCode >= 200 &&
          headResp.statusCode < 400 &&
          !headType.contains('text/html')) {
        return true;
      }
    } catch (_) {}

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
      final getType = (getResp.headers['content-type'] ?? '').toLowerCase();
      return getResp.statusCode >= 200 &&
          getResp.statusCode < 400 &&
          !getType.contains('text/html');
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
      final resolved = baseUri.resolve(raw);
      if (resolved.scheme != 'https') continue;
      final full = resolved.toString();
      final lower = full.toLowerCase();
      if (_adKeywords.any(lower.contains)) continue;
      if (seen.add(full)) urls.add(full);
    }

    return urls;
  }
}
