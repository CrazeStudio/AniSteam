import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import '../models/anime_models.dart';

class AbyssQuality {
  const AbyssQuality({
    required this.label,
    required this.size,
    required this.md5Id,
    required this.resId,
    required this.baseUrl,
  });

  final String label;
  final int size;
  final String md5Id;
  final String resId;
  final String baseUrl;
}

/// Pure Dart Abyss AES-256-CTR + MD5 decryption and singleton loopback
/// HTTP Range streaming proxy matching `CrazeStudio/AniSteam-2`
/// `ProviderPlaybackResolver.kt`.
class AbyssProxy {
  AbyssProxy._();

  static const int chunkSize = 2097152; // 2 MiB
  static const int _maxCachedChunks = 8;
  static const String _abyssOrigin = 'https://abysscdn.com';
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36';

  static final RegExp _digitsOnly = RegExp(r'^\d+$');
  static final RegExp _validVideoId = RegExp(r'^[A-Za-z0-9_-]{3,128}$');
  static final RegExp _validSub = RegExp(r'^[A-Za-z0-9-]+$');
  static final RegExp _datasRegex =
      RegExp(r"""(?:const|let|var)\s+datas\s*=\s*["']([^"']+)["']""");

  static HttpServer? _server;
  static Future<HttpServer>? _starting;
  static final Map<String, List<AbyssQuality>> _qualitiesByVideoId = {};
  static final LinkedHashMap<String, Uint8List> _chunkCache =
      LinkedHashMap<String, Uint8List>();
  static final http.Client _proxyClient = http.Client();

  /// Computes lowercase hex MD5 digest.
  /// If [input] matches `^\d+$`, maps each digit char `'0'..'9'` to raw byte
  /// `0..9`; otherwise encodes as UTF-8 bytes.
  static String md5Hex(String input) {
    final List<int> bytes;
    if (_digitsOnly.hasMatch(input)) {
      bytes = List<int>.generate(
        input.length,
        (i) => input.codeUnitAt(i) - 0x30,
        growable: false,
      );
    } else {
      bytes = utf8.encode(input);
    }
    return md5.convert(bytes).toString().toLowerCase();
  }

  /// Transforms [data] with AES-256-CTR using UTF-8 bytes of [keyHex] (32 bytes)
  /// as the key and the first 16 bytes of that key as the IV.
  static Uint8List aesCtrTransform(Uint8List data, String keyHex) {
    final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
    final ivBytes = Uint8List.fromList(keyBytes.sublist(0, 16));
    final cipher = CTRStreamCipher(AESEngine())
      ..init(
        false,
        ParametersWithIV<KeyParameter>(KeyParameter(keyBytes), ivBytes),
      );
    return cipher.process(data);
  }

  /// Encrypts the chunk path for [q] and [fragmentIndex] using
  /// `md5Hex('${q.size}')`, then Base64-encodes twice without trailing `=`.
  static String buildToken(AbyssQuality q, int fragmentIndex) {
    final rawPath =
        '/mp4/${q.md5Id}/${q.resId}/${q.size}/$chunkSize/$fragmentIndex';
    final keyHex = md5Hex('${q.size}');
    final encrypted = aesCtrTransform(
      Uint8List.fromList(utf8.encode(rawPath)),
      keyHex,
    );
    final firstPass = base64Encode(encrypted).replaceAll(RegExp(r'=+$'), '');
    return base64Encode(utf8.encode(firstPass)).replaceAll(RegExp(r'=+$'), '');
  }

  static String? _extractVideoId(String pageUrl) {
    final uri = Uri.tryParse(pageUrl.trim());
    if (uri == null) return null;

    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    String? candidate;

    if (host == 'player.abyssplayer.com') {
      candidate = segments.isNotEmpty ? segments.first : uri.queryParameters['v'];
    } else if (host == 'short.ink' || host == 'www.short.ink') {
      candidate = segments.isNotEmpty ? segments.last : uri.queryParameters['v'];
    } else {
      candidate = uri.queryParameters['v'];
    }

    if (candidate == null) return null;
    final trimmed = candidate.trim();
    return _validVideoId.hasMatch(trimmed) ? trimmed : null;
  }

  static String _unescapeHtml(String input) {
    return input
        .replaceAll('&quot;', '"')
        .replaceAll('&#34;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
  }

  static String _qualityLabel(Map<String, dynamic> entry, String resId, int size) {
    final rawLabel = (entry['label'] ?? entry['res'] ?? '').toString().trim();
    if (rawLabel.isNotEmpty) return rawLabel;

    final lowerRes = resId.toLowerCase();
    if (lowerRes.contains('1080') || size >= 800000000) return '1080p';
    if (lowerRes.contains('720') || size >= 400000000) return '720p';
    if (lowerRes.contains('480') || size >= 180000000) return '480p';
    if (lowerRes.contains('360')) return '360p';
    return resId.isNotEmpty ? resId : 'Auto';
  }

  static Future<HttpServer> _ensureServer() async {
    final current = _server;
    if (current != null) return current;

    final pending = _starting;
    if (pending != null) return pending;

    final startFuture = () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(_listen(server));
      _server = server;
      return server;
    }();

    _starting = startFuture;
    try {
      return await startFuture;
    } finally {
      _starting = null;
    }
  }

  /// Stops the loopback proxy and clears per-video metadata and fragment caches.
  /// Primarily useful for deterministic tests and application shutdown.
  static Future<void> shutdown() async {
    final server = _server;
    _server = null;
    _chunkCache.clear();
    _qualitiesByVideoId.clear();
    if (server != null) {
      await server.close(force: true);
    }
  }

  static Future<void> _listen(HttpServer server) async {
    await for (final request in server) {
      unawaited(_handleRequest(request));
    }
  }

  static Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.bufferOutput = false;
    var responseStarted = false;
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }

      // Expected path: /abyss/<videoId>/<index>.mp4
      final segments = request.uri.pathSegments;
      if (segments.length != 3 ||
          segments[0] != 'abyss' ||
          !segments[2].endsWith('.mp4')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final videoId = segments[1];
      final indexStr = segments[2].substring(0, segments[2].length - 4);
      final qualityIndex = int.tryParse(indexStr);
      final qualities = _qualitiesByVideoId[videoId];

      if (qualityIndex == null ||
          qualities == null ||
          qualityIndex < 0 ||
          qualityIndex >= qualities.length) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final quality = qualities[qualityIndex];
      final totalSize = quality.size;
      if (totalSize <= 0) {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
        return;
      }

      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');

      int start = 0;
      int end = totalSize - 1;
      bool isPartial = false;

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final rangeSpec = rangeHeader.substring('bytes='.length).split(',').first.trim();
        final parts = rangeSpec.split('-');
        if (parts.length == 2) {
          final startStr = parts[0].trim();
          final endStr = parts[1].trim();
          if (startStr.isEmpty && endStr.isNotEmpty) {
            final suffixLength = int.tryParse(endStr);
            if (suffixLength != null && suffixLength > 0) {
              start = (totalSize - suffixLength).clamp(0, totalSize - 1);
              end = totalSize - 1;
              isPartial = true;
            }
          } else {
            final parsedStart = int.tryParse(startStr);
            final parsedEnd = endStr.isNotEmpty ? int.tryParse(endStr) : totalSize - 1;
            if (parsedStart == null ||
                parsedEnd == null ||
                parsedStart < 0 ||
                parsedStart >= totalSize ||
                parsedEnd < parsedStart) {
              response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
              response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
              await response.close();
              return;
            }
            start = parsedStart;
            end = parsedEnd >= totalSize ? totalSize - 1 : parsedEnd;
            isPartial = true;
          }
        }
      }

      final contentLength = end - start + 1;
      response.statusCode =
          isPartial ? HttpStatus.partialContent : HttpStatus.ok;
      if (isPartial) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalSize',
        );
      }
      response.headers.contentLength = contentLength;

      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      int currentOffset = start;
      while (currentOffset <= end) {
        final fragmentIndex = currentOffset ~/ chunkSize;
        final chunkBytes = await _fetchChunk(videoId, qualityIndex, quality, fragmentIndex);
        if (chunkBytes == null || chunkBytes.isEmpty) {
          throw HttpException('Abyss CDN returned an incomplete fragment at index $fragmentIndex.');
        }

        final chunkStartByte = fragmentIndex * chunkSize;
        final sliceStart = currentOffset - chunkStartByte;
        if (sliceStart >= chunkBytes.length) {
          throw HttpException('Abyss fragment $fragmentIndex does not contain the requested byte offset.');
        }

        final remaining = end - currentOffset + 1;
        final available = chunkBytes.length - sliceStart;
        final bytesToWrite = remaining < available ? remaining : available;

        if (bytesToWrite <= 0) {
          throw HttpException('Abyss proxy could not advance the requested byte range.');
        }
        responseStarted = true;
        response.add(chunkBytes.sublist(sliceStart, sliceStart + bytesToWrite));
        await response.flush();
        currentOffset += bytesToWrite;
      }

      await response.close();
    } catch (error) {
      try {
        if (!responseStarted) {
          response.statusCode = HttpStatus.badGateway;
          response.headers.removeAll(HttpHeaders.contentLengthHeader);
          response.write('Abyss stream error: $error');
        } else {
          response.addError(error);
        }
        await response.close();
      } catch (_) {}
    }
  }

  static Future<Uint8List?> _fetchChunk(
    String videoId,
    int qualityIndex,
    AbyssQuality quality,
    int fragmentIndex,
  ) async {
    final cacheKey = '$videoId:$qualityIndex:$fragmentIndex';
    final cached = _chunkCache.remove(cacheKey);
    if (cached != null) {
      // Re-insert to mark as most recently used.
      _chunkCache[cacheKey] = cached;
      return cached;
    }

    final remainingBytes = quality.size - fragmentIndex * chunkSize;
    if (remainingBytes <= 0) return null;
    final expected = remainingBytes < chunkSize ? remainingBytes : chunkSize;

    final token = buildToken(quality, fragmentIndex);
    final url = Uri.parse('${quality.baseUrl}/sora/${quality.size}/$token');
    final resp = await _proxyClient
        .get(
          url,
          headers: const {
            'User-Agent': _defaultUserAgent,
            'Referer': '$_abyssOrigin/',
          },
        )
        .timeout(const Duration(seconds: 35));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return null;
    }

    final downloaded = resp.bodyBytes;
    if (downloaded.length != expected) {
      return null;
    }

    _chunkCache[cacheKey] = downloaded;
    while (_chunkCache.length > _maxCachedChunks) {
      _chunkCache.remove(_chunkCache.keys.first);
    }
    return downloaded;
  }

  /// Resolves an Abyss embed/page URL into local loopback MP4 [PlaybackSource]
  /// variants sorted descending by size.
  static Future<List<PlaybackSource>> resolveAbyss(
    String pageUrl, {
    http.Client? client,
  }) async {
    final videoId = _extractVideoId(pageUrl);
    if (videoId == null) {
      throw FormatException('Unsupported Abyss player URL or missing video ID: $pageUrl');
    }

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;

    try {
      final cdnUri = Uri.parse('$_abyssOrigin/').replace(
        queryParameters: {'v': videoId},
      );
      final resp = await httpClient
          .get(
            cdnUri,
            headers: {
              'User-Agent': _defaultUserAgent,
              'Referer': pageUrl,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Abyss metadata endpoint returned HTTP ${resp.statusCode}.', uri: cdnUri);
      }

      final html = _unescapeHtml(resp.body);
      final match = _datasRegex.firstMatch(html);
      if (match == null) throw const FormatException('Abyss page did not expose its datas metadata declaration.');

      final encoded = match.group(1)?.replaceAll(RegExp(r'\s+'), '');
      if (encoded == null || encoded.isEmpty) throw const FormatException('Abyss metadata declaration was empty.');

      final paddedEncoded = encoded.padRight((encoded.length + 3) ~/ 4 * 4, '=');
      final envelopeJson = latin1.decode(base64Decode(paddedEncoded));
      final envelope = jsonDecode(envelopeJson);
      if (envelope is! Map<String, dynamic>) throw const FormatException('Abyss metadata envelope was not a JSON object.');

      final userId = (envelope['user_id'] ?? '').toString();
      final slug = (envelope['slug'] ?? '').toString();
      final md5Id = (envelope['md5_id'] ?? '').toString();
      final mediaStr = envelope['media'];
      if (mediaStr is! String || mediaStr.isEmpty) throw const FormatException('Abyss metadata envelope did not contain encrypted media.');

      final keyHex = md5Hex('$userId:$slug:$md5Id');
      final encryptedMedia = Uint8List.fromList(latin1.encode(mediaStr));
      final decryptedBytes = aesCtrTransform(encryptedMedia, keyHex);
      final metadata = jsonDecode(utf8.decode(decryptedBytes));
      if (metadata is! Map<String, dynamic>) throw const FormatException('Abyss decrypted metadata was not a JSON object.');
      final mp4 = metadata['mp4'];
      if (mp4 is! Map<String, dynamic>) throw const FormatException('Abyss decrypted metadata did not contain MP4 sources.');

      final domains = mp4['domains'];
      final sources = mp4['sources'];
      final mp4Md5IdRaw = (mp4['md5_id'] ?? md5Id).toString().trim();
      final mp4Md5IdNumber = int.tryParse(mp4Md5IdRaw);
      if (mp4Md5IdNumber == null) throw const FormatException('Abyss returned an invalid MP4 media ID.');
      final mp4Md5Id = mp4Md5IdNumber.toString();
      if (domains is! List || domains.isEmpty || sources is! List || sources.isEmpty) {
        throw const FormatException('Abyss returned no CDN domains or quality sources.');
      }

      final primaryDomain = domains.first.toString().trim().toLowerCase();
      if (!RegExp(r'^[a-z0-9.-]+$').hasMatch(primaryDomain) ||
          primaryDomain.startsWith('.') ||
          primaryDomain.endsWith('.') ||
          primaryDomain.contains('..')) throw const FormatException('Abyss returned an invalid CDN domain.');
      final dotIndex = primaryDomain.indexOf('.');
      if (dotIndex < 1) throw const FormatException('Abyss CDN domain has no subdomain suffix.');
      final domainSuffix = primaryDomain.substring(dotIndex + 1);

      final qualities = <AbyssQuality>[];
      for (final rawSource in sources) {
        if (rawSource is! Map) continue;
        final entry = Map<String, dynamic>.from(rawSource);
        final sub = (entry['sub'] ?? '').toString().trim();
        final resIdRaw = (entry['res_id'] ?? entry['resId'] ?? entry['id'] ?? '').toString().trim();
        final resIdNumber = int.tryParse(resIdRaw);
        final sizeRaw = entry['size'];
        final size = sizeRaw is num ? sizeRaw.toInt() : int.tryParse('$sizeRaw') ?? 0;
        if (sub.isEmpty || !_validSub.hasMatch(sub) || resIdNumber == null || resIdNumber < 0 || size <= 0) {
          continue;
        }

        final cdnHost = '$sub.$domainSuffix';
        if (cdnHost.contains('..')) continue;

        final baseUrl = 'https://$cdnHost';
        final label = _qualityLabel(entry, resIdNumber.toString(), size);
        if (label.trim().isEmpty) continue;
        qualities.add(
          AbyssQuality(
            label: label,
            size: size,
            md5Id: mp4Md5Id,
            resId: resIdNumber.toString(),
            baseUrl: baseUrl,
          ),
        );
      }

      if (qualities.isEmpty) throw const FormatException('Abyss metadata contained no valid quality entries.');
      qualities.sort((a, b) => b.size.compareTo(a.size));

      _qualitiesByVideoId[videoId] = qualities;
      final server = await _ensureServer();
      final host = server.address.address;
      final port = server.port;

      return List<PlaybackSource>.generate(
        qualities.length,
        (index) {
          final q = qualities[index];
          return PlaybackSource(
            url: 'http://$host:$port/abyss/$videoId/$index.mp4',
            format: StreamFormat.mp4,
            provider: 'Abyss',
            quality: q.label,
            isEmbed: false,
          );
        },
        growable: false,
      );
    } finally {
      if (shouldClose) httpClient.close();
    }
  }
}
