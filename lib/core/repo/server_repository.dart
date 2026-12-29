import '../api/anisteam_api.dart';
import '../api/provider_playback_resolver.dart';
import '../config/api_config.dart';
import '../models/anime_models.dart';

class ServerRepository {
  ServerRepository({AniSteamApi? api}) : _api = api ?? AniSteamApi();
  final AniSteamApi _api;
  final Map<String, List<ServerEntry>> _serverCache = {};

  Future<List<ServerEntry>> getServers({
    required AnimeProvider provider,
    required String episodeId,
    bool forceRefresh = false,
  }) async {
    final key = '${provider.id}:$episodeId';
    if (!forceRefresh && _serverCache.containsKey(key)) return _serverCache[key]!;
    final servers = await _api.fetchServers(provider: provider, episodeId: episodeId);
    _serverCache[key] = servers;
    return servers;
  }

  Future<List<PlaybackSource>> resolveSources({
    required AnimeProvider provider,
    required String episodeId,
    required ServerEntry server,
  }) async {
    final raw = await _api.fetchSourcesRaw(
      provider: provider,
      episodeId: episodeId,
      server: server.name.toLowerCase(),
      category: server.category,
    );
    return ProviderPlaybackResolver.resolve(raw, serverHeaders: server.headers);
  }

  void clearCache() => _serverCache.clear();
}
