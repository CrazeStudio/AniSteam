import 'package:anisteam/core/api/provider_playback_resolver.dart';
import 'package:anisteam/core/api/playback_quality_resolver.dart';
import 'package:anisteam/core/config/api_config.dart';
import 'package:anisteam/core/models/anime_models.dart';
import 'package:anisteam/core/utils/header_validator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

    test('captures only public HTTP(S) media resource URLs', () {
      expect(ProviderPlaybackResolver.isCapturableProviderMediaUrl('https://cdn.example/master.m3u8?token=abc'), isTrue);
      expect(ProviderPlaybackResolver.isCapturableProviderMediaUrl('https://cdn.example/video.mp4'), isTrue);
      expect(ProviderPlaybackResolver.isCapturableProviderMediaUrl('https://cdn.example/manifest.mpd'), isTrue);
      expect(ProviderPlaybackResolver.isCapturableProviderMediaUrl('blob:https://player.example/video'), isFalse);
      expect(ProviderPlaybackResolver.isCapturableProviderMediaUrl('https://player.example/watch'), isFalse);
    });

    test('Ravok extraction loads the page, forwards cookies, and resolves HLS', () async {
      var pageLoaded = false;
      var apiCalled = false;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          pageLoaded = true;
          return http.Response(
            '<html>Ravok player</html>',
            200,
            request: request,
            headers: {'set-cookie': 'session=test-session; Path=/; HttpOnly'},
          );
        }
        apiCalled = true;
        expect(pageLoaded, isTrue);
        expect(request.url.path, '/player/index.php');
        expect(request.url.queryParameters['data'], 'abc12345');
        expect(request.url.queryParameters['do'], 'getVideo');
        expect(request.headers['cookie'], contains('session=test-session'));
        expect(request.bodyFields['hash'], 'abc12345');
        return http.Response(
          '{"hls":true,"videoSource":"/media/master.m3u8"}',
          200,
          request: request,
        );
      });

      final source = await ProviderPlaybackResolver.resolveUrl(
        'https://play.ravok.buzz/video/abc12345',
        client: client,
      );

      expect(apiCalled, isTrue);
      expect(source.provider, 'Ravok');
      expect(source.isEmbed, isFalse);
      expect(source.format, StreamFormat.hls);
      expect(source.url, 'https://play.ravok.buzz/media/master.m3u8');
      expect(source.headers['Referer'], 'https://play.ravok.buzz/video/abc12345');
    });
  });

  group('PlaybackQualityResolver', () {
    test('parses relative HLS variants and preserves signed query strings', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://cdn.example/master.m3u8?token=abc');
        return http.Response(
          '#EXTM3U\\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=1280x720\\n'
          '720/index.m3u8?token=abc\\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=650000,RESOLUTION=854x480\\n'
          '../480/index.m3u8?token=abc\\n',
          200,
          request: request,
          headers: {'content-type': 'application/vnd.apple.mpegurl'},
        );
      });

      final sources = await PlaybackQualityResolver.parseHlsQualities(
        'https://cdn.example/master.m3u8?token=abc',
        provider: 'Test',
        client: client,
      );

      expect(sources.map((source) => source.quality).toList(),
          ['Auto', '720p', '480p']);
      expect(sources[1].url,
          'https://cdn.example/720/index.m3u8?token=abc');
      expect(sources[2].url,
          'https://cdn.example/480/index.m3u8?token=abc');
      expect(sources.every((source) => source.format == StreamFormat.hls),
          isTrue);
    });

    test('returns Auto when the playlist is a media playlist', () async {
      final client = MockClient((request) async => http.Response(
            '#EXTM3U\\n#EXTINF:6.0,\\nsegment-1.ts\\n',
            200,
            request: request,
          ));

      final sources = await PlaybackQualityResolver.parseHlsQualities(
        'https://cdn.example/media.m3u8',
        provider: 'Test',
        client: client,
      );

      expect(sources, hasLength(1));
      expect(sources.single.quality, 'Auto');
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
