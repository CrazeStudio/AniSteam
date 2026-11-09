import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:http/http.dart' as http;

const _abyssBase = 'https://abysscdn.com';
const _abyssFragmentSize = 2 * 1024 * 1024;
const _abyssUserAgent = 'AbyssPythonDownloader/1.0';

class AbyssVideoSource {
  const AbyssVideoSource({
    required this.videoId,
    required this.label,
    required this.size,
    required this.resId,
    required this.md5Id,
    required this.subdomain,
    required this.cdnDomain,
    required this.playerUrl,
  });

  final String videoId;
  final String label;
  final int size;
  final int resId;
  final int md5Id;
  final String subdomain;
  final String cdnDomain;
  final String playerUrl;

  String get cdnHost => '$subdomain.$cdnDomain';
  String get displayLabel => label.isEmpty ? 'Abyss video' : label;
}

class AbyssPlayerResolver {
  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{3,128}$');

  static bool supports(String value) {
    final uri = Uri.tryParse(value);
    final host = uri?.host.toLowerCase() ?? '';
    const allowedHosts = {
      'player.abyssplayer.com',
      'abysscdn.com', 'www.abysscdn.com',
      'playhydrax.com', 'www.playhydrax.com',
      'zplayer.io', 'www.zplayer.io',
      'short.ink', 'www.short.ink',
    };
    return uri != null &&
        uri.scheme == 'https' &&
        allowedHosts.contains(host);
  }

  static String videoIdFromUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !supports(value)) {
      throw const FormatException('Unsupported Abyss extractor URL.');
    }
    final host = uri.host.toLowerCase();
    String id;
    if (host == 'player.abyssplayer.com') {
      id = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
    } else if (host.endsWith('abysscdn.com') ||
        host.endsWith('playhydrax.com') ||
        host.endsWith('zplayer.io')) {
      id = uri.queryParameters['v'] ?? '';
    } else {
      id = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    }
    if (!_idPattern.hasMatch(id)) {
      throw const FormatException('Abyss URL does not contain a valid video ID.');
    }
    return id;
  }

  static Future<List<AbyssVideoSource>> resolve(String playerUrl) async {
    final videoId = videoIdFromUrl(playerUrl);
    final response = await http.get(
      Uri.parse('$_abyssBase/?v=${Uri.encodeQueryComponent(videoId)}'),
      headers: {
        'User-Agent': _abyssUserAgent,
        'Referer': playerUrl,
        'Accept': 'text/html,application/xhtml+xml',
      },
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Abyss metadata request failed (HTTP ${response.statusCode}).');
    }

    final rawPage = utf8.decode(response.bodyBytes, allowMalformed: true);
    // The reference extractor HTML-unescapes the response before locating
    // the embedded metadata. Mirror that behavior for encoded page markup.
    final page = rawPage
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&amp;', '&');
    final match = RegExp(r'''const\s+datas\s*=\s*["']([^"']+)["']''').firstMatch(page);
    if (match == null) {
      throw const FormatException('Abyss did not return its encoded video metadata.');
    }

    late final Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(latin1.decode(base64.decode(match.group(1)!)));
      if (decoded is! Map) throw const FormatException();
      envelope = Map<String, dynamic>.from(decoded);
    } catch (_) {
      throw const FormatException('Abyss metadata envelope could not be decoded.');
    }

    final userId = envelope['user_id'];
    final slug = envelope['slug'];
    final md5IdRaw = envelope['md5_id'];
    final media = envelope['media'];
    if (userId == null || slug == null || md5IdRaw == null || media is! String) {
      throw const FormatException('Abyss metadata is missing required fields.');
    }

    final mediaKey = '$userId:$slug:$md5IdRaw';
    final key = _md5Hex(mediaKey);
    final cipherBytes = latin1.encode(media);
    // Match the original AnimeDrive-Scapper extractor exactly:
    // AES-256-CTR uses the complete 32-byte MD5 hex string as the key,
    // while its first 16 bytes seed the CTR counter.
    final iv = encrypt.IV.fromUtf8(key.substring(0, 16));
    final aes = encrypt.Encrypter(encrypt.AES(
      encrypt.Key.fromUtf8(key),
      mode: encrypt.AESMode.ctr,
      padding: null,
    ));
    late final Map<String, dynamic> payload;
    try {
      final plain = aes.decryptBytes(encrypt.Encrypted(Uint8List.fromList(cipherBytes)), iv: iv);
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map) throw const FormatException();
      payload = Map<String, dynamic>.from(decoded);
    } catch (_) {
      throw const FormatException('Abyss video metadata could not be decrypted.');
    }

    final mp4 = payload['mp4'];
    final sources = mp4 is Map ? mp4['sources'] : null;
    final domains = mp4 is Map ? mp4['domains'] : null;
    final domain = domains is List && domains.isNotEmpty ? domains.first.toString() : '';
    final md5Id = int.tryParse(md5IdRaw.toString());
    if (md5Id == null || !_validDomain(domain) || sources is! List) {
      throw const FormatException('Abyss returned invalid CDN source information.');
    }

    final result = <AbyssVideoSource>[];
    for (final item in sources) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final label = (map['label'] ?? '').toString();
      final size = int.tryParse((map['size'] ?? '').toString()) ?? 0;
      final resId = int.tryParse((map['res_id'] ?? '').toString());
      final sub = (map['sub'] ?? '').toString();
      if (size <= 0 || size > 20 * 1024 * 1024 * 1024 || resId == null ||
          !RegExp(r'^[A-Za-z0-9-]+$').hasMatch(sub)) {
        continue;
      }
      result.add(AbyssVideoSource(
        videoId: videoId,
        label: label,
        size: size,
        resId: resId,
        md5Id: md5Id,
        subdomain: sub,
        cdnDomain: domain.substring(domain.indexOf('.') + 1),
        playerUrl: playerUrl,
      ));
    }
    result.sort((a, b) => a.size.compareTo(b.size));
    if (result.isEmpty) throw const FormatException('Abyss returned no supported MP4 qualities.');
    return result;
  }

  static bool _validDomain(String value) =>
      value.contains('.') &&
      RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(value) &&
      !value.startsWith('.') &&
      !value.endsWith('.') &&
      !value.contains('..');

  static String _md5Hex(String value) => crypto.md5.convert(utf8.encode(value)).toString();
}

String _md5DigestHex(List<int> input) => crypto.md5.convert(input).toString();

class AbyssLocalProxy {
  AbyssLocalProxy._(this._server, this.source, this._firstSegment);

  final HttpServer _server;
  final AbyssVideoSource source;
  final Uint8List _firstSegment;
  final LinkedHashMap<int, Uint8List> _segmentCache = LinkedHashMap<int, Uint8List>();
  final Map<int, Future<Uint8List>> _segmentRequests = <int, Future<Uint8List>>{};
  bool _closed = false;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/video.mp4');

  static Future<AbyssLocalProxy> start(AbyssVideoSource source) async {
    // Probe and cache the first media fragment before exposing the local URL.
    // This turns CDN/token failures into a useful error instead of a player
    // surface that appears to load forever.
    final firstSegment = await _fetchSegment(source, 0)
        .timeout(const Duration(seconds: 35));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    final proxy = AbyssLocalProxy._(server, source, firstSegment);
    proxy._segmentCache[0] = firstSegment;
    server.listen(proxy._handle);
    return proxy;
  }

  static Future<Uint8List> _fetchSegment(AbyssVideoSource source, int index) async {
    final expected = math.min(
      _abyssFragmentSize,
      source.size - index * _abyssFragmentSize,
    );
    if (expected <= 0) throw HttpException('Abyss segment index is outside the video.');
    final token = _segmentToken(source, index);
    final uri = Uri.https(source.cdnHost, '/sora/${source.size}/$token');
    // Match AnimeDrive-Scapper: the CDN segment request uses the
    // Abyss metadata origin as Referer; do not add a synthetic Origin header.
    final headers = <String, String>{
      'User-Agent': _abyssUserAgent,
      'Referer': '$_abyssBase/',
      'Accept': '*/*',
      'Accept-Encoding': 'identity',
      'Connection': 'keep-alive',
    };
    final response = await http.get(uri, headers: headers)
        .timeout(const Duration(seconds: 35));
    if (response.statusCode != HttpStatus.ok) {
      final detail = response.statusCode == HttpStatus.forbidden
          ? ' (CDN rejected the player-origin request; the link may be expired or restricted)'
          : '';
      throw HttpException('Abyss CDN returned HTTP ${response.statusCode} for segment $index$detail.');
    }
    if (response.bodyBytes.length != expected) {
      throw HttpException(
        'Abyss CDN returned an incomplete segment (${response.bodyBytes.length}/$expected bytes).',
      );
    }
    return Uint8List.fromList(response.bodyBytes);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (_closed || request.uri.path != '/video.mp4' ||
        (request.method != 'GET' && request.method != 'HEAD')) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    var start = 0;
    var end = source.size - 1;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null) {
      final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(rangeHeader.trim());
      if (match == null || (match.group(1)!.isEmpty && match.group(2)!.isEmpty)) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${source.size}');
        await response.close();
        return;
      }
      if (match.group(1)!.isEmpty) {
        final suffix = int.tryParse(match.group(2)!) ?? 0;
        if (suffix <= 0) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${source.size}');
          await response.close();
          return;
        }
        start = math.max(0, source.size - suffix);
      } else {
        start = int.parse(match.group(1)!);
        end = match.group(2)!.isEmpty ? source.size - 1 : int.parse(match.group(2)!);
      }
      if (start >= source.size || end < start) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${source.size}');
        await response.close();
        return;
      }
      end = math.min(end, source.size - 1);
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${source.size}');
    } else {
      response.statusCode = HttpStatus.ok;
    }

    final length = end - start + 1;
    response.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentLengthHeader, length)
      ..set(HttpHeaders.contentTypeHeader, 'video/mp4')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    if (request.method == 'HEAD') {
      await response.close();
      return;
    }

    try {
      await response.addStream(_readRange(start, end));
      await response.close();
    } catch (_) {
      response.statusCode = HttpStatus.badGateway;
      try { await response.close(); } catch (_) {}
    }
  }

  Future<Uint8List> _segment(int index) {
    final cached = _segmentCache.remove(index);
    if (cached != null) {
      _segmentCache[index] = cached;
      return Future.value(cached);
    }
    return _segmentRequests.putIfAbsent(index, () async {
      try {
        final bytes = await _fetchSegment(source, index);
        _segmentCache[index] = bytes;
        // Bounded rolling cache: smooth playback/seeking without retaining
        // an entire large video in device memory.
        while (_segmentCache.length > 8) {
          _segmentCache.remove(_segmentCache.keys.first);
        }
        return bytes;
      } finally {
        _segmentRequests.remove(index);
      }
    });
  }

  Stream<List<int>> _readRange(int start, int end) async* {
    final first = start ~/ _abyssFragmentSize;
    final last = end ~/ _abyssFragmentSize;
    for (var index = first; index <= last; index++) {
      final bytes = await _segment(index);
      // Fetch upcoming fragments while the current one is consumed.
      for (var ahead = 1; ahead <= 2 && index + ahead <= last + 2; ahead++) {
        final nextIndex = index + ahead;
        if (nextIndex * _abyssFragmentSize < source.size) {
          unawaited(_segment(nextIndex).catchError((_) => Uint8List(0)));
        }
      }
      final segmentStart = index * _abyssFragmentSize;
      final from = math.max(0, start - segmentStart);
      final to = math.min(bytes.length, end - segmentStart + 1);
      if (to > from) yield bytes.sublist(from, to);
    }
  }

  static String _segmentToken(AbyssVideoSource source, int index) {
    // Original extractor's Kotlin-compatible derivation converts each
    // decimal digit to its numeric byte before MD5 (e.g. 2048 -> [2,0,4,8]).
    final sizeBytes = source.size.toString().codeUnits
        .map((digit) => digit - 0x30).toList(growable: false);
    final key = _md5DigestHex(sizeBytes);
    final path = '/mp4/${source.md5Id}/${source.resId}/${source.size}/$_abyssFragmentSize/$index';
    // The original extractor uses AES-256-CTR with the full 32-byte MD5 hex
    // key and the first 16 bytes as the initial counter/IV.
    final aes = encrypt.Encrypter(encrypt.AES(
      encrypt.Key.fromUtf8(key),
      mode: encrypt.AESMode.ctr,
      padding: null,
    ));
    final encrypted = aes.encrypt(path, iv: encrypt.IV.fromUtf8(key.substring(0, 16))).bytes;
    final first = base64.encode(encrypted).replaceAll('=', '');
    return base64.encode(ascii.encode(first)).replaceAll('=', '');
  }
}
