import 'package:anisteam/core/api/provider_playback_resolver.dart';
import 'package:anisteam/core/config/api_config.dart';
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
    test('detects HLS, DASH, MP4, WebM formats accurately', () {
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/master.m3u8'), StreamFormat.hls);
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/manifest.mpd'), StreamFormat.dash);
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/video.webm'), StreamFormat.webm);
      expect(ProviderPlaybackResolver.detectFormat('https://cdn.example/stream', mimeType: 'application/dash+xml'), StreamFormat.dash);
    });

    test('identifies Ravok and Abyss player hosts', () {
      expect(ProviderPlaybackResolver.isRavokHost('https://play.ravok.buzz/player'), isTrue);
      expect(ProviderPlaybackResolver.isAbyssHost('https://abysscdn.com/?v=abc'), isTrue);
      expect(ProviderPlaybackResolver.isAbyssHost('https://example.com/'), isFalse);
    });
  });

  group('AniSteam-2 models', () {
    test('parses WatchStatus enum ids accurately', () {
      expect(WatchStatus.fromId('watching'), WatchStatus.watching);
      expect(WatchStatus.fromId('on_hold'), WatchStatus.onHold);
      expect(WatchStatus.fromId('unknown'), WatchStatus.planned);
    });
  });
}
