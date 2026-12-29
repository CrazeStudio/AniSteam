import 'package:anisteam/core/api/provider_playback_resolver.dart';
import 'package:anisteam/core/models/anime_models.dart';
import 'package:anisteam/core/utils/header_validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HeaderValidator', () {
    test('rejects CRLF injection values and preserves safe headers', () {
      final sanitized = HeaderValidator.sanitize({
        'Referer': 'https://example.com/',
        'X-Bad': 'ok\r\nInjected: yes',
        'X-Nul': 'abc\x00def',
        'Invalid Name': 'value',
      });
      expect(sanitized.containsKey('Referer'), isTrue);
      expect(sanitized.containsKey('X-Bad'), isFalse);
      expect(sanitized.containsKey('X-Nul'), isFalse);
      expect(sanitized.containsKey('Invalid Name'), isFalse);
    });
  });

  group('ProviderPlaybackResolver', () {
    test('detects HLS and DASH formats accurately', () {
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/master.m3u8'), StreamFormat.hls);
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/manifest.mpd'), StreamFormat.dash);
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/stream', mimeType: 'application/dash+xml'), StreamFormat.dash);
    });

    test('propagates sanitized server headers to resolved sources', () {
      final sources = ProviderPlaybackResolver.resolve(
        {'sources': [{'url': 'https://cdn.example/video.m3u8', 'quality': '1080p'}]},
        serverHeaders: {'Referer': 'https://player.example/', 'Cookie': 'bad\nvalue'},
      );
      expect(sources, hasLength(1));
      expect(sources.first.format, StreamFormat.hls);
      expect(sources.first.headers['Referer'], 'https://player.example/');
      expect(sources.first.headers.containsKey('Cookie'), isFalse);
    });
  });
}
