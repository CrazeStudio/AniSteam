import 'package:flutter_test/flutter_test.dart';
import 'package:anisteam/core/api.dart';

void main() {
  test('classifies MovieBox DASH manifests as native direct streams', () {
    const manifest = 'https://sbcdnw.example.test/dash/episode_1080/index.mpd';
    expect(AniApi.isDashUrl(manifest), isTrue);
    expect(AniApi.isDirectUrl(manifest), isTrue);

    const choice = StreamChoice(
      title: '1080p DASH',
      url: manifest,
      type: 'dash',
    );
    expect(choice.isDash, isTrue);
    expect(choice.isDirect, isTrue);
  });

  test('preserves MovieBox request headers and edge-cache cookie', () {
    final choices = AniApi.parseStreamPayload({
      'data': {
        'streams': [
          {
            'source': 'MovieBox H5 Play Info',
            'format': 'DASH',
            'quality': '1080p',
            'url': 'https://sbcdnw.example.test/dash/episode_1080/index.mpd',
            'headers': {
              'User-Agent': 'MovieBox-Test-Agent',
              'Referer': 'https://api.inmoviebox.com/',
            },
            'cookie': 'Edge-Cache-Cookie=urlprefix=dGVzdA:sign=abc:t=123',
          },
        ],
      },
    }, 'MovieBox H5 Play Info');

    expect(choices, hasLength(1));
    final stream = choices.single;
    expect(stream.isDash, isTrue);
    expect(stream.isDirect, isTrue);
    expect(stream.headers['User-Agent'], 'MovieBox-Test-Agent');
    expect(stream.headers['Referer'], 'https://api.inmoviebox.com/');
    expect(stream.headers['Cookie'], 'Edge-Cache-Cookie=urlprefix=dGVzdA:sign=abc:t=123');
  });

  test('does not treat a manifest referer header as a second media URL', () {
    final choices = AniApi.parseStreamPayload({
      'streams': [
        {
          'format': 'MP4',
          'url': 'https://cdn.example.test/video/episode.mp4?sign=abc',
          'headers': {
            'Referer': 'https://api.inmoviebox.com/',
            'User-Agent': 'MovieBox-Test-Agent',
          },
        },
      ],
    }, 'MovieBox H5 Play Info');

    expect(choices, hasLength(1));
    expect(choices.single.isDirect, isTrue);
    expect(choices.single.url, contains('/video/episode.mp4'));
  });

 }
