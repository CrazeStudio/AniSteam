import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/anime_models.dart';
import '../utils/header_validator.dart';
import 'abyss_proxy.dart';
import 'provider_playback_resolver.dart';

/// Resolves multi-quality playback sources for Abyss proxy embeds and HLS master playlists.
class PlaybackQualityResolver {
  const PlaybackQualityResolver._();

  static final RegExp _hlsResRegex = RegExp(r'RESOLUTION=(\d+)x(\d+)');
  static final RegExp _hlsBwRegex = RegExp(r'BANDWIDTH=(\d+)');
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36';

  static Future<List<PlaybackSource>> resolveAllQualities(
    String rawUrl, {
    Map<String, String> serverHeaders = const {},
    http.Client? client,
  }) async {
    final cleanUrl = rawUrl.trim();
    final safeHeaders = HeaderValidator.sanitize(serverHeaders);

    if (ProviderPlaybackResolver.isAbyssHost(cleanUrl)) {
      final abyssSources = await AbyssProxy.resolveAbyss(cleanUrl, client: client);
      if (abyssSources.isNotEmpty) return abyssSources;
      throw StateError('Abyss extraction returned no playable sources.');
    }

    final primary = await ProviderPlaybackResolver.resolveUrl(
      cleanUrl,
      serverHeaders: safeHeaders,
      client: client,
    );

    if (!primary.isEmbed && primary.format == StreamFormat.hls) {
      return parseHlsQualities(
        primary.url,
        provider: primary.provider,
        headers: primary.headers,
        client: client,
      );
    }

    return [primary];
  }

  static Future<List<PlaybackSource>> parseHlsQualities(
    String masterUrl, {
    required String provider,
    Map<String, String> headers = const {},
    http.Client? client,
  }) async {
    final auto = PlaybackSource(
      url: masterUrl,
      format: StreamFormat.hls,
      provider: provider,
      quality: 'Auto',
      headers: headers,
    );

    final masterUri = Uri.tryParse(masterUrl);
    if (masterUri == null) return [auto];

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;

    try {
      final reqHeaders = HeaderValidator.sanitize({
        'User-Agent': _defaultUserAgent,
        ...headers,
      });

      final resp = await httpClient
          .get(masterUri, headers: reqHeaders)
          .timeout(const Duration(seconds: 8));

      if (resp.statusCode < 200 || resp.statusCode >= 300) return [auto];

      final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
      if (!body.contains('#EXT-X-STREAM-INF')) return [auto];

      final lines = const LineSplitter().convert(body);
      final byHeight = <int, _HlsVariant>{};

      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (!line.startsWith('#EXT-X-STREAM-INF')) continue;

        final resMatch = _hlsResRegex.firstMatch(line);
        final height = resMatch != null ? int.tryParse(resMatch.group(2) ?? '') : null;
        final bwMatch = _hlsBwRegex.firstMatch(line);
        final bandwidth = bwMatch != null ? (int.tryParse(bwMatch.group(1) ?? '') ?? 0) : 0;

        String? variantUrl;
        for (var j = i + 1; j < lines.length; j++) {
          final next = lines[j].trim();
          if (next.isEmpty) continue;
          if (next.startsWith('#')) continue;
          variantUrl = next;
          i = j;
          break;
        }

        if (variantUrl == null || height == null || height <= 0) continue;

        final absoluteUrl = masterUri.resolve(variantUrl).toString();
        final existing = byHeight[height];
        if (existing == null || bandwidth > existing.bandwidth) {
          byHeight[height] = _HlsVariant(
            height: height,
            bandwidth: bandwidth,
            url: absoluteUrl,
          );
        }
      }

      if (byHeight.isEmpty) return [auto];

      final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
      final variants = heights.map((h) {
        final v = byHeight[h]!;
        return PlaybackSource(
          url: v.url,
          format: StreamFormat.hls,
          provider: provider,
          quality: '${v.height}p',
          headers: headers,
        );
      }).toList();

      return [auto, ...variants];
    } catch (_) {
      return [auto];
    } finally {
      if (shouldClose) httpClient.close();
    }
  }
}

class _HlsVariant {
  const _HlsVariant({
    required this.height,
    required this.bandwidth,
    required this.url,
  });

  final int height;
  final int bandwidth;
  final String url;
}
