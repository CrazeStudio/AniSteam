import 'dart:convert';
import 'dart:typed_data';
import 'package:anisteam/core/api/abyss_proxy.dart';
import 'package:anisteam/core/api/provider_playback_resolver.dart';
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


  group('AbyssProxy', () {
    test('extracts native MP4 sources from player.abyssplayer.com URLs', () async {
      addTearDown(AbyssProxy.shutdown);
      const videoId = 'dqvi26UZ6';
      const userId = 'user-42';
      const slug = 'sample-video';
      const md5Id = '987654321';
      final metadata = jsonEncode({
        'mp4': {
          'domains': ['edge.abysscdn.com'],
          'md5_id': md5Id,
          'sources': [
            {
              'label': '720p',
              'size': 4194304,
              'res_id': '12',
              'sub': 'cdn-a',
            },
          ],
        },
      });
      final encryptedMedia = AbyssProxy.aesCtrTransform(
        Uint8List.fromList(utf8.encode(metadata)),
        AbyssProxy.md5Hex('$userId:$slug:$md5Id'),
      );
      final envelope = jsonEncode({
        'user_id': userId,
        'slug': slug,
        'md5_id': md5Id,
        'media': latin1.decode(encryptedMedia),
      });
      final encoded = base64Encode(latin1.encode(envelope)).replaceAll('=', '');
      var requestedVideoId = '';
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.host, 'abysscdn.com');
        requestedVideoId = request.url.queryParameters['v'] ?? '';
        expect(request.headers['Referer'], 'https://player.abyssplayer.com/$videoId');
        return http.Response(
          '<script>let datas = "$encoded";</script>',
          200,
          request: request,
        );
      });

      final sources = await AbyssProxy.resolveAbyss(
        'https://player.abyssplayer.com/$videoId',
        client: client,
      );

      expect(requestedVideoId, videoId);
      expect(sources, hasLength(1));
      expect(sources.single.provider, 'Abyss');
      expect(sources.single.quality, '720p');
      expect(sources.single.format, StreamFormat.mp4);
      expect(sources.single.isEmbed, isFalse);
      expect(sources.single.url, startsWith('http://127.0.0.1:'));
      client.close();
    });

    test('rejects malformed Abyss metadata instead of returning an empty source list', () async {
      final client = MockClient((request) async => http.Response(
            '<script>const somethingElse = "not-player-data";</script>',
            200,
            request: request,
          ));
      await expectLater(
        AbyssProxy.resolveAbyss(
          'https://player.abyssplayer.com/dqvi26UZ6',
          client: client,
        ),
        throwsA(isA<FormatException>()),
      );
      client.close();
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
