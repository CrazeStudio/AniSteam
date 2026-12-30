import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../api/anisteam_api.dart';
import '../api/playback_quality_resolver.dart';
import '../config/api_config.dart';
import '../models/anime_models.dart';

class _ResolvedCacheEntry {
  _ResolvedCacheEntry(this.sources, this.storedAt);
  final List<PlaybackSource> sources;
  final DateTime storedAt;
  bool get isFresh => DateTime.now().difference(storedAt) <= ApiConfig.resolveCacheTtl;
}

/// Mirrors `CrazeStudio/AniSteam-2` `ServerRepository.kt`:
/// - 24h memory + SharedPreferences server list cache
/// - 2m in-memory resolved URL cache
/// - In-flight request deduplication
/// - Skips `api/episode/sources` when `server.embed` is already HTTP/HTTPS
class ServerRepository {
  ServerRepository({AniSteamApi? api}) : _api = api ?? AniSteamApi();

  final AniSteamApi _api;
  final Map<String, List<ServerEntry>> _serverMemory = {};
  final Map<String, _ResolvedCacheEntry> _resolvedCache = {};
  final Map<String, Future<List<ServerEntry>>> _inFlightServers = {};
  final Map<String, Future<List<PlaybackSource>>> _inFlightResolve = {};
  final Map<String, String> _embedUrlByServerId = {};

  String? embedUrlForServer(String serverId) => _embedUrlByServerId[serverId];

  Future<List<ServerEntry>> getServers({
    required AnimeItem anime,
    required EpisodeItem episode,
    bool forceRefresh = false,
  }) async {
    final key = '${anime.provider.id}:${episode.id}';

    if (!forceRefresh) {
      final mem = _serverMemory[key];
      if (mem != null) return mem;

      final prefs = await SharedPreferences.getInstance();
      final savedJson = prefs.getString('server_cache_$key');
      final savedTime = prefs.getInt('server_cache_${key}_time');
      if (savedJson != null && savedTime != null) {
        final age = DateTime.now().millisecondsSinceEpoch - savedTime;
        if (age <= ApiConfig.serverCacheTtl.inMilliseconds) {
          final decoded = jsonDecode(savedJson);
          if (decoded is List) {
            final parsed = decoded
                .whereType<Map>()
                .map((m) => ServerEntry.fromJson(Map<String, dynamic>.from(m)))
                .toList(growable: false);
            _serverMemory[key] = parsed;
            return parsed;
          }
        }
      }
    }

    final existing = _inFlightServers[key];
    if (existing != null) return existing;

    final future = _api.fetchServers(anime: anime, episode: episode).then((servers) async {
      _serverMemory[key] = servers;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'server_cache_$key',
        jsonEncode(servers.map((e) => e.toJson()).toList()),
      );
      await prefs.setInt('server_cache_${key}_time', DateTime.now().millisecondsSinceEpoch);
      return servers;
    }).whenComplete(() {
      // Must not return the removed future, or this request never completes.
      _inFlightServers.remove(key);
    });

    _inFlightServers[key] = future;
    return future;
  }

  Future<List<PlaybackSource>> resolveServerQualities({required ServerEntry server}) async {
    final key = '${server.id}:${server.embed ?? ''}';
    final cached = _resolvedCache[key];
    if (cached != null && cached.isFresh) return cached.sources;

    final existing = _inFlightResolve[key];
    if (existing != null) return existing;

    final future = () async {
      final targetUrl = server.hasDirectEmbed
          ? server.embed!
          : await _api.fetchEmbedUrl(serverId: server.id);
      _embedUrlByServerId[server.id] = targetUrl;
      final sources = await PlaybackQualityResolver.resolveAllQualities(
        targetUrl,
        serverHeaders: server.headers,
      );
      _resolvedCache[key] = _ResolvedCacheEntry(sources, DateTime.now());
      return sources;
    }().whenComplete(() {
      // Must not return the removed future, or this request never completes.
      _inFlightResolve.remove(key);
    });

    _inFlightResolve[key] = future;
    return future;
  }

  Future<PlaybackSource> resolveServer({required ServerEntry server}) async {
    return (await resolveServerQualities(server: server)).first;
  }
  Future<({List<ServerEntry> working, Map<String, List<PlaybackSource>> resolved, Map<String, String> errors})> probeAndFilterServers(List<ServerEntry> servers) async {
    final resolved = <String, List<PlaybackSource>>{};
    final errors = <String, String>{};

    // Extraction is a capability check, not a reason to hide a provider.
    // Keep embeds visible so the player can offer manual selection/fallback.
    await Future.wait(servers.map((server) async {
      try {
        final sources = await resolveServerQualities(server: server)
            .timeout(const Duration(seconds: 18));
        final playable = sources
            .where((source) => !source.isEmbed && source.url.isNotEmpty)
            .toList(growable: false);
        if (playable.isNotEmpty) {
          resolved[server.id] = playable;
        } else {
          errors[server.name] = 'No native stream was extracted; embedded fallback is available.';
        }
      } catch (error) {
        errors[server.name] = error.toString().replaceFirst('Exception: ', '');
      }
    }));

    return (working: List<ServerEntry>.unmodifiable(servers), resolved: resolved, errors: errors);
  }
  Future<void> clearCache() async {
    _serverMemory.clear();
    _resolvedCache.clear();
    _embedUrlByServerId.clear();
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((k) => k.startsWith('server_cache_')).toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
  }
}
