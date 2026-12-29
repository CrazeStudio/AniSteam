import '../models/anime_models.dart';
import '../utils/header_validator.dart';

class ProviderPlaybackResolver {
  const ProviderPlaybackResolver._();

  static StreamFormat detectFormat(String url, {String? mimeType}) {
    final lowerMime = (mimeType ?? '').toLowerCase();
    if (lowerMime.contains('mpegurl') || lowerMime.contains('hls')) return StreamFormat.hls;
    if (lowerMime.contains('dash+xml') || lowerMime.contains('mpd')) return StreamFormat.dash;
    if (lowerMime.contains('mp4')) return StreamFormat.mp4;

    final lowerPath = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (lowerPath.endsWith('.m3u8')) return StreamFormat.hls;
    if (lowerPath.endsWith('.mpd')) return StreamFormat.dash;
    if (lowerPath.endsWith('.mp4') || lowerPath.endsWith('.m4v')) return StreamFormat.mp4;
    return StreamFormat.unknown;
  }

  static List<PlaybackSource> resolve(
    Map<String, dynamic> payload, {
    Map<String, String> serverHeaders = const {},
  }) {
    final data = payload['data'] is Map<String, dynamic>
        ? payload['data'] as Map<String, dynamic>
        : payload;
    final baseHeaders = <String, String>{
      ...HeaderValidator.sanitize(serverHeaders),
      if (data['headers'] is Map<String, dynamic>)
        ...HeaderValidator.sanitize(data['headers'] as Map<String, dynamic>),
    };
    final subtitles = _parseSubtitles(data['tracks'] ?? data['subtitles']);
    final intro = _parseRange(data['intro']);
    final outro = _parseRange(data['outro']);
    final rawSources = data['sources'];
    if (rawSources is! List) return const [];

    final resolved = <PlaybackSource>[];
    for (final entry in rawSources) {
      if (entry is! Map<String, dynamic>) continue;
      final url = (entry['url'] ?? entry['file'] ?? '').toString().trim();
      if (url.isEmpty) continue;
      final entryHeaders = entry['headers'] is Map<String, dynamic>
          ? HeaderValidator.sanitize(entry['headers'] as Map<String, dynamic>)
          : const <String, String>{};
      resolved.add(
        PlaybackSource(
          url: url,
          format: detectFormat(url, mimeType: entry['type']?.toString() ?? entry['mimeType']?.toString()),
          quality: (entry['quality'] ?? entry['label'] ?? 'Auto').toString(),
          headers: Map<String, String>.unmodifiable({...baseHeaders, ...entryHeaders}),
          subtitles: subtitles,
          introStart: intro.$1,
          introEnd: intro.$2,
          outroStart: outro.$1,
          outroEnd: outro.$2,
        ),
      );
    }
    return resolved;
  }

  static List<SubtitleTrack> _parseSubtitles(dynamic raw) {
    if (raw is! List) return const [];
    final tracks = <SubtitleTrack>[];
    for (final entry in raw) {
      if (entry is! Map<String, dynamic>) continue;
      final kind = (entry['kind'] ?? 'captions').toString().toLowerCase();
      if (kind == 'thumbnails') continue;
      final url = (entry['file'] ?? entry['url'] ?? '').toString().trim();
      if (url.isEmpty) continue;
      tracks.add(SubtitleTrack(
        url: url,
        label: (entry['label'] ?? entry['lang'] ?? 'Subtitles').toString(),
        isDefault: entry['default'] == true,
      ));
    }
    return tracks;
  }

  static (int?, int?) _parseRange(dynamic raw) {
    if (raw is! Map<String, dynamic>) return (null, null);
    final start = int.tryParse(raw['start']?.toString() ?? '');
    final end = int.tryParse(raw['end']?.toString() ?? '');
    if (start == null || end == null || end <= start) return (null, null);
    return (start, end);
  }
}
