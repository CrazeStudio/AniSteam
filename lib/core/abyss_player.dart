import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:http/http.dart' as http;

const _abyssBase = 'https://abysscdn.com';
const _abyssFragmentSize = 2 * 1024 * 1024;
const _abyssUserAgent = 'AniSteam-AbyssPlayer/1.0';

class AbyssVideoSource {
  const AbyssVideoSource({
    required this.videoId,
    required this.label,
    required this.size,
    required this.resId,
    required this.md5Id,
    required this.subdomain,
    required this.cdnDomain,
  });

  final String videoId;
  final String label;
  final int size;
  final int resId;
  final int md5Id;
  final String subdomain;
  final String cdnDomain;

  String get cdnHost => '$subdomain.$cdnDomain';
  String get displayLabel => label.isEmpty ? 'Abyss video' : label;
}

class AbyssPlayerResolver {
  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{3,128}$');

  static bool supports(String value) {
    final uri = Uri.tryParse(value);
    final host = uri?.host.toLowerCase() ?? '';
    return uri != null &&
        uri.scheme == 'https' &&
        (host == 'player.abyssplayer.com' || host.endsWith('.abyssplayer.com'));
  }

  static String videoIdFromUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !supports(value)) {
      throw const FormatException('Unsupported AbyssPlayer URL.');
    }
    final id = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
    if (!_idPattern.hasMatch(id)) {
      throw const FormatException('AbyssPlayer URL does not contain a valid video ID.');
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

    final page = utf8.decode(response.bodyBytes, allowMalformed: true);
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

  static String _md5Hex(String value) {
    // Small pure-Dart MD5 implementation is avoided here: package:crypto is
    // used by the helper below to keep the protocol derivation deterministic.
    return _md5DigestHex(utf8.encode(value));
  }
}

String _md5DigestHex(List<int> input) {
  // RFC 1321 MD5, implemented locally so the downloader has no backend dependency.
  final bytes = <int>[...input, 0x80];
  while (bytes.length % 64 != 56) {
    bytes.add(0);
  }
  final bitLength = input.length * 8;
  for (var i = 0; i < 8; i++) {
    bytes.add((bitLength >> (8 * i)) & 0xff);
  }
  const shifts = [
    7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
    5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
    4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
    6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
  ];
  final constants = List<int>.generate(64, (i) => (0x100000000 * (math.sin(i + 1).abs())).floor());
  var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
  int rotl(int x, int n) => ((x << n) | (x >> (32 - n))) & 0xffffffff;
  for (var offset = 0; offset < bytes.length; offset += 64) {
    final words = List<int>.generate(16, (i) =>
        bytes[offset + i * 4] |
        (bytes[offset + i * 4 + 1] << 8) |
        (bytes[offset + i * 4 + 2] << 16) |
        (bytes[offset + i * 4 + 3] << 24));
    var a = a0, b = b0, c = c0, d = d0;
    for (var i = 0; i < 64; i++) {
      int f, g;
      if (i < 16) {
        f = (b & c) | ((~b) & d); g = i;
      } else if (i < 32) {
        f = (d & b) | ((~d) & c); g = (5 * i + 1) % 16;
      } else if (i < 48) {
        f = b ^ c ^ d; g = (3 * i + 5) % 16;
      } else {
        f = c ^ (b | (~d)); g = (7 * i) % 16;
      }
      final sum = (a + f + constants[i] + words[g]) & 0xffffffff;
      final next = (b + rotl(sum, shifts[i])) & 0xffffffff;
      a = d; d = c; c = b; b = next;
    }
    a0 = (a0 + a) & 0xffffffff;
    b0 = (b0 + b) & 0xffffffff;
    c0 = (c0 + c) & 0xffffffff;
    d0 = (d0 + d) & 0xffffffff;
  }
  final out = <int>[];
  for (final word in [a0, b0, c0, d0]) {
    for (var i = 0; i < 4; i++) {
      out.add((word >> (8 * i)) & 0xff);
    }
  }
  return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class AbyssLocalProxy {
  AbyssLocalProxy._(this._server, this.source);

  final HttpServer _server;
  final AbyssVideoSource source;
  bool _closed = false;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/video.mp4');

  static Future<AbyssLocalProxy> start(AbyssVideoSource source) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    final proxy = AbyssLocalProxy._(server, source);
    server.listen(proxy._handle);
    return proxy;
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

  Stream<List<int>> _readRange(int start, int end) async* {
    final first = start ~/ _abyssFragmentSize;
    final last = end ~/ _abyssFragmentSize;
    for (var index = first; index <= last; index++) {
      final expected = math.min(_abyssFragmentSize, source.size - index * _abyssFragmentSize);
      final token = _segmentToken(source, index);
      final uri = Uri.https(source.cdnHost, '/sora/${source.size}/$token');
      final response = await http.get(uri, headers: const {
        'User-Agent': _abyssUserAgent,
        'Referer': 'https://abysscdn.com/',
      }).timeout(const Duration(seconds: 90));
      if (response.statusCode != HttpStatus.ok || response.bodyBytes.length != expected) {
        throw HttpException('Abyss CDN segment $index failed (HTTP ${response.statusCode}).');
      }
      final segmentStart = index * _abyssFragmentSize;
      final from = math.max(0, start - segmentStart);
      final to = math.min(expected, end - segmentStart + 1);
      if (to > from) yield response.bodyBytes.sublist(from, to);
    }
  }

  static String _segmentToken(AbyssVideoSource source, int index) {
    final key = _md5DigestHex(utf8.encode(source.size.toString()));
    final path = '/mp4/${source.md5Id}/${source.resId}/${source.size}/$_abyssFragmentSize/$index';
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
