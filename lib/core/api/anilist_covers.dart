import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;

/// Looks up official cover art on AniList, batching titles to limit requests.
class AniListCovers {
  AniListCovers._();
  static final AniListCovers instance = AniListCovers._();

  static const int _batchSize = 10;
  final http.Client _client = http.Client();
  final Map<String, Future<String?>> _cache = {};
  final Map<String, Completer<String?>> _pending = {};
  Timer? _timer;
  bool _busy = false;

  Future<String?> find(String title) {
    final key = _clean(title);
    if (key.isEmpty) return Future.value(null);
    final cached = _cache[key];
    if (cached != null) return cached;
    final completer = Completer<String?>();
    _cache[key] = completer.future;
    _pending[key] = completer;
    _schedule(const Duration(milliseconds: 80));
    return completer.future;
  }

  String _clean(String title) => title
      .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\b(hindi|english|tamil|telugu)?\s*(dubbed|subbed|dub|sub)\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  void _schedule(Duration delay) {
    if (_busy || (_timer?.isActive ?? false)) return;
    _timer = Timer(delay, _flush);
  }

  Future<void> _flush() async {
    _busy = true;
    final titles = _pending.keys.take(_batchSize).toList();
    final waiting = [for (final t in titles) _pending.remove(t)!];
    final results = List<String?>.filled(titles.length, null);
    var ok = false;
    try {
      final indexes = List.generate(titles.length, (i) => i);
      final params = indexes.map((i) => '\$s$i:String').join(',');
      final fields = indexes
          .map((i) => 'a$i:Page(perPage:1){media(search:\$s$i,type:ANIME){coverImage{extraLarge large}}}')
          .join(' ');
      final response = await _client
          .post(
            Uri.parse('https://graphql.anilist.co'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({
              'query': 'query($params){$fields}',
              'variables': {for (final i in indexes) 's$i': titles[i]},
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = (jsonDecode(response.body) as Map)['data'] as Map;
        for (var i = 0; i < titles.length; i++) {
          final media = (data['a$i'] as Map?)?['media'] as List?;
          if (media != null && media.isNotEmpty) {
            final cover = (media.first as Map)['coverImage'] as Map?;
            results[i] = (cover?['large'] ?? cover?['extraLarge']) as String?;
          }
        }
        ok = true;
      }
    } catch (_) {
      // Fall back to the feed's own poster.
    }
    for (var i = 0; i < titles.length; i++) {
      // Do not cache failed requests, so they can be tried again later.
      if (!ok) _cache.remove(titles[i]);
      waiting[i].complete(results[i]);
    }
    _busy = false;
    if (_pending.isNotEmpty) _schedule(Duration(seconds: max(2, ok ? 2 : 10)));
  }
}
