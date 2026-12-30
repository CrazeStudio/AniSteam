import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/api/mission_movie_api.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import 'player_screen.dart';
import 'embed_player_screen.dart';

class MovieDetailsScreen extends StatefulWidget {
  const MovieDetailsScreen({
    super.key,
    required this.initialItem,
    required this.api,
    required this.serverRepository,
    required this.library,
  });

  final MovieItem initialItem;
  final MissionMovieApi api;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<MovieDetailsScreen> createState() => _MovieDetailsScreenState();
}

class _MovieDetailsScreenState extends State<MovieDetailsScreen> {
  MovieDetails? _details;
  List<MovieEpisode> _episodes = const [];
  List<MoviePlayerCandidate> _candidates = const [];
  bool _loadingDetails = true;
  bool _loadingEpisodes = false;
  bool _loadingProviders = true;
  String? _detailsError;
  String? _episodesError;
  String? _providersError;
  String? _extractingProvider;
  String? _inlineNotice;
  int? _autoPlayingEpisode;
  bool _autoPlayingWatchNow = false;

  int _season = 1;
  int _episode = 1;

int _fallbackEpisodeExtra = 0;

  MovieItem get _item {
    final base = widget.initialItem;
    final d = _details?.item;
    if (d == null) return base;
    final t = d.title.trim();
    final title = (t.isEmpty || t == 'Untitled') ? base.title : t;
    final poster = d.posterUrl.trim().isNotEmpty ? d.posterUrl : base.posterUrl;
    final backdrop = (d.backdropUrl != null && d.backdropUrl!.trim().isNotEmpty)
        ? d.backdropUrl
        : base.backdropUrl;
    return MovieItem(
      id: d.id != 0 ? d.id : base.id,
      title: title,
      mediaType: d.mediaType.isNotEmpty ? d.mediaType : base.mediaType,
      posterUrl: poster,
      backdropUrl: backdrop,
      overview: (d.overview != null && d.overview!.trim().isNotEmpty) ? d.overview : base.overview,
      year: (d.year != null && d.year!.trim().isNotEmpty) ? d.year : base.year,
      rating: (d.rating != null && d.rating!.trim().isNotEmpty) ? d.rating : base.rating,
      watchUrl: d.watchUrl ?? base.watchUrl,
      source: d.source.isNotEmpty ? d.source : base.source,
    );
  }
  int get _maxSeasons {
    final count = _details?.seasonCount ?? 1;
    return count > 0 ? count : 1;
  }

  List<MovieSeason> get _seasonOptions {
    final seasons = _details?.seasons ?? const <MovieSeason>[];
    final valid = seasons.where((s) => s.seasonNumber > 0).toList();
    if (valid.isNotEmpty) return valid;
    return List.generate(
      _maxSeasons,
      (i) => MovieSeason(
        seasonNumber: i + 1,
        name: 'Season ${i + 1}',
        episodeCount: 0,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadDetails();
    if (widget.initialItem.isTv) {
      _loadEpisodes();
    }
    _loadCandidates();
  }

  Future<void> _loadDetails() async {
    setState(() {
      _loadingDetails = true;
      _detailsError = null;
    });
    try {
      final result = await widget.api.details(
        id: widget.initialItem.id,
        type: widget.initialItem.mediaType,
      );
      if (!mounted) return;
      setState(() {
        _details = result;
        _loadingDetails = false;
      });
      if (result.item.isTv) {
        final seasonOpts = _seasonOptions;
        if (seasonOpts.isNotEmpty &&
            !seasonOpts.any((s) => s.seasonNumber == _season)) {
          _season = seasonOpts.first.seasonNumber;
          _episode = 1;
        }
        _loadEpisodes();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailsError = e.toString();
        _loadingDetails = false;
      });
    }
  }

  Future<void> _loadEpisodes() async {
    setState(() {
      _loadingEpisodes = true;
      _episodesError = null;
    });
    try {
      final list = await widget.api.episodes(
        id: _item.id,
        season: _season,
      );
      if (!mounted) return;
      setState(() {
        _episodes = list;
        _loadingEpisodes = false;
        if (list.isNotEmpty &&
            !list.any((ep) => ep.episodeNumber == _episode)) {
          _episode = list.first.episodeNumber;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _episodesError = e.toString();
        _loadingEpisodes = false;
      });
    }
  }

  Future<void> _loadCandidates() async {
    setState(() {
      _loadingProviders = true;
      _providersError = null;
      _inlineNotice = null;
    });
    try {
      final isTv = widget.initialItem.isTv;
      final list = await widget.api.embedCandidates(
        id: widget.initialItem.id,
        type: widget.initialItem.mediaType,
        season: isTv ? _season : null,
        episode: isTv ? _episode : null,
        verify: true,
      );
      final sorted = List<MoviePlayerCandidate>.from(list)
        ..sort((a, b) {
          int rank(MoviePlayerCandidate c) {
            if (c.hasDirectMedia) return 0;
            if (c.isOnline) return 1;
            if (c.status.toLowerCase() == 'offline') return 3;
            return 2;
          }
          return rank(a).compareTo(rank(b));
        });
      if (!mounted) return;
      setState(() {
        _candidates = sorted;
        _loadingProviders = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _providersError = e.toString();
        _loadingProviders = false;
      });
    }
  }

  Future<void> _launchPlayer(
    MoviePlayerCandidate candidate, {
    required String url,
    required ServerEntry serverEntry,
  }) async {
    final item = _item;
    final anime = AnimeItem(
      id: 'movie_${item.mediaType}_${item.id}',
      title: item.title,
      posterUrl: item.posterUrl,
      bannerUrl: item.backdropUrl,
      type: item.isTv ? 'TV' : 'MOVIE',
      rating: item.rating,
      year: item.year,
      synopsis: item.overview,
      genres: _details?.genres ?? const [],
    );
    final selectedEp = _episodes
        .where((e) => e.episodeNumber == _episode)
        .cast<MovieEpisode?>()
        .firstOrNull;
    final episodeItem = EpisodeItem(
      id: item.isTv
          ? 'movie_${item.id}_s${_season}_e$_episode'
          : 'movie_${item.id}',
      number: item.isTv ? _episode : 1,
      title: item.isTv
          ? (selectedEp != null
              ? 'S$_season E$_episode • ${selectedEp.name}'
              : 'S$_season E$_episode')
          : item.title,
      url: url,
    );
    debugPrint('Launching PlayerScreen with server: ${serverEntry.name}');
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          anime: anime,
          episodes: [episodeItem],
          initialIndex: 0,
          serverRepository: widget.serverRepository,
          library: widget.library, initialServers: [serverEntry],
        ),
      ),
    );
  }

  bool _isRealMediaUrl(String? u) {
    if (u == null || u.trim().isEmpty) return false;
    final lower = u.toLowerCase();
    return lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('.mpd') ||
        lower.contains('.webm');
  }

  Future<void> _extractAndPlay(MoviePlayerCandidate candidate) async {
    setState(() {
      _extractingProvider = candidate.provider;
      _inlineNotice = null;
    });
    if (_isRealMediaUrl(candidate.directMedia)) {
      final directServer = ServerEntry(
        id: '${candidate.provider}_direct',
        name: candidate.provider,
        type: 'sub',
        embed: candidate.directMedia!,
      );
      setState(() => _extractingProvider = null);
      await _launchPlayer(
        candidate,
        url: candidate.directMedia!,
        serverEntry: directServer,
      );
      return;
    }
    final onlineList = _candidates.where((c) => c.isOnline && c.bestEmbedUrl.isNotEmpty).toList();
    final providers = onlineList.isNotEmpty ? onlineList : _candidates.where((c) => c.bestEmbedUrl.isNotEmpty).toList();
    final idx = providers.indexWhere((c) => c.provider == candidate.provider && c.bestEmbedUrl == candidate.bestEmbedUrl);
    setState(() => _extractingProvider = null);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EmbedPlayerScreen(
          title: _item.title,
          subtitle: _item.isTv ? 'S$_season E$_episode' : (_item.year ?? ''),
          providers: providers.isNotEmpty ? providers : [candidate],
          initialIndex: idx >= 0 ? idx : 0,
        ),
      ),
    );
  }

  MoviePlayerCandidate? _pickBestCandidate() {
    if (_candidates.isEmpty) return null;
    final direct = _candidates
        .where((c) => _isRealMediaUrl(c.directMedia))
        .cast<MoviePlayerCandidate?>()
        .firstOrNull;
    if (direct != null) return direct;
    final online = _candidates
        .where((c) => c.isOnline)
        .cast<MoviePlayerCandidate?>()
        .firstOrNull;
    if (online != null) return online;
    return _candidates.first;
  }

  Future<void> _selectEpisodeAndPlay(int epNumber) async {
    if (_autoPlayingEpisode != null || _autoPlayingWatchNow) return;
    setState(() {
      _episode = epNumber;
      _autoPlayingEpisode = epNumber;
      _inlineNotice = null;
    });
    try {
      await _loadCandidates();
      if (!mounted) return;
      final best = _pickBestCandidate();
      if (best == null) {
        setState(() {
          _inlineNotice = 'No playable server found for S$_season E$epNumber.';
        });
        return;
      }
      await _extractAndPlay(best);
    } finally {
      if (mounted) {
        setState(() => _autoPlayingEpisode = null);
      }
    }
  }

  Future<void> _watchNow() async {
    if (_autoPlayingEpisode != null || _autoPlayingWatchNow) return;
    setState(() {
      _autoPlayingWatchNow = true;
      _inlineNotice = null;
    });
    try {
      if (_candidates.isEmpty || _loadingProviders) {
        await _loadCandidates();
      }
      if (!mounted) return;
      final best = _pickBestCandidate();
      if (best == null) {
        setState(() {
          _inlineNotice = 'No playable server found. Please try again.';
        });
        return;
      }
      await _extractAndPlay(best);
    } finally {
      if (mounted) {
        setState(() => _autoPlayingWatchNow = false);
      }
    }
  }

  String? _formatRuntime(int? minutes) {
    if (minutes == null || minutes <= 0) return null;
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  void _openRelated(MovieItem related) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MovieDetailsScreen(
          initialItem: related,
          api: widget.api,
          serverRepository: widget.serverRepository,
          library: widget.library,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final details = _details;
    final heroUrl = (item.backdropUrl != null && item.backdropUrl!.isNotEmpty)
        ? item.backdropUrl!
        : item.posterUrl;
    final runtimeLabel = _formatRuntime(details?.runtimeMinutes);
    final relatedItems = <MovieItem>[
      if (details != null) ...details.similar,
      if (details != null) ...details.recommendations,
    ];

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 300,
            pinned: true,
            backgroundColor: AppTheme.bg,
            foregroundColor: AppTheme.textPrimary,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (heroUrl.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: heroUrl,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) =>
                          const ColoredBox(color: AppTheme.surface),
                    )
                  else
                    const ColoredBox(color: AppTheme.surface),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x66060608),
                          Color(0x33060608),
                          AppTheme.bg,
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 96,
                            height: 142,
                            child: item.posterUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: item.posterUrl,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, __, ___) =>
                                        const ColoredBox(
                                      color: AppTheme.surfaceHigh,
                                      child: Icon(Icons.movie_outlined,
                                          color: AppTheme.textSecondary),
                                    ),
                                  )
                                : const ColoredBox(
                                    color: AppTheme.surfaceHigh,
                                    child: Icon(Icons.movie_outlined,
                                        color: AppTheme.textSecondary),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  gradient: AppTheme.primaryGradient,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  item.isTv ? 'TV' : 'MOVIE',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textPrimary,
                                  height: 1.15,
                                ),
                              ),
                              if (details?.tagline != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  details!.tagline!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontStyle: FontStyle.italic,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (item.rating != null)
                      _metaChip(
                        '★ ${item.rating}',
                        accent: AppTheme.accent,
                      ),
                    if (item.year != null) _metaChip(item.year!),
                    if (runtimeLabel != null) _metaChip(runtimeLabel),
                    if (details?.status != null) _metaChip(details!.status!),
                    for (final genre in details?.genres ?? const <String>[])
                      _metaChip(genre),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AppTheme.primaryGradient,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primary.withValues(alpha: 0.35),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _autoPlayingWatchNow ? null : _watchNow,
                        child: Center(
                          child: _autoPlayingWatchNow
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.play_arrow_rounded,
                                      color: Colors.white,
                                      size: 24,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      item.isTv
                                          ? 'Watch Now • S$_season E$_episode'
                                          : 'Watch Now',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                        letterSpacing: 0.3,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_loadingDetails) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(
                    color: AppTheme.primary,
                    backgroundColor: AppTheme.surfaceHigh,
                  ),
                ],
                if (_detailsError != null) ...[
                  const SizedBox(height: 12),
                  _errorCard(_detailsError!, _loadDetails),
                ],
                if (item.isTv) ...[
                  const SizedBox(height: 20),
                  _sectionHeader('Seasons'),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _seasonOptions.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, index) {
                        final s = _seasonOptions[index];
                        final selected = s.seasonNumber == _season;
                        final label = s.episodeCount > 0
                            ? 'S${s.seasonNumber} (${s.episodeCount})'
                            : 'Season ${s.seasonNumber}';
                        return ChoiceChip(
                          label: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? Colors.white
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          selected: selected,
                          selectedColor: AppTheme.primary,
                          backgroundColor: AppTheme.surfaceHigh,
                          side: BorderSide(
                            color: selected
                                ? AppTheme.primary
                                : AppTheme.border,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          onSelected: (_) {
                            if (selected) return;
                            setState(() {
                              _season = s.seasonNumber;
                              _episode = 1;
                            });
                            _loadEpisodes();
                            _loadCandidates();
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  _sectionHeader('Episodes'),
                  const SizedBox(height: 10),
                  if (_loadingEpisodes)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(
                          color: AppTheme.primary,
                        ),
                      ),
                    )
                 else if (_episodesError != null || _episodes.isEmpty) ...[
                    if (_episodesError != null)
                      _errorCard(_episodesError!, _loadEpisodes)
                    else
                      _glassCard(
                        child: const Text(
                          'No episode details available for this season. Select an episode below:',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final activeSeason = _seasonOptions
                            .where((s) => s.seasonNumber == _season)
                            .cast<MovieSeason?>()
                            .firstOrNull;
                        final baseCount = (activeSeason != null && activeSeason.episodeCount > 0)
                            ? activeSeason.episodeCount
                            : 12;
                        final totalCount = baseCount + _fallbackEpisodeExtra;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (int ep = 1; ep <= totalCount; ep++)
                              ChoiceChip(
                                avatar: _autoPlayingEpisode == ep
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : null,
                                label: Text('EP $ep'),
                                selected: _episode == ep,
                                selectedColor: AppTheme.primary,
                                backgroundColor: AppTheme.surfaceGlass,
                                labelStyle: TextStyle(
                                  color: _episode == ep ? Colors.white : AppTheme.textPrimary,
                                  fontWeight: _episode == ep ? FontWeight.w700 : FontWeight.w500,
                                ),
                                onSelected: (_) {
                                  _selectEpisodeAndPlay(ep);
                                },
                              ),
                            ActionChip(
                              label: const Text('+12'),
                              backgroundColor: AppTheme.surfaceHigh,
                              labelStyle: const TextStyle(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w700,
                              ),
                              onPressed: () {
                                setState(() => _fallbackEpisodeExtra += 12);
                              },
                            ),
                          ],
                        );
                      },
                    ),
                  ]
                  else
                    ..._episodes.map(_buildEpisodeTile),
                ],
                const SizedBox(height: 22),
                _sectionHeader('Player Providers'),
                const SizedBox(height: 10),
                if (_inlineNotice != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceGlass,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      _inlineNotice!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
                if (_loadingProviders)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: CircularProgressIndicator(color: AppTheme.primary),
                    ),
                  )
                else if (_providersError != null)
                  _errorCard(_providersError!, _loadCandidates)
                else if (_candidates.isEmpty)
                  _glassCard(
                    child: const Text(
                      'No player candidates returned for this title.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                else
                  ..._candidates.map(_buildProviderTile),
                if (item.overview != null && item.overview!.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _sectionHeader('Overview'),
                  const SizedBox(height: 10),
                  _glassCard(
                    child: Text(
                      item.overview!,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
                if (details != null && details.cast.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _sectionHeader('Cast'),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: details.cast.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, index) => _metaChip(details.cast[index]),
                    ),
                  ),
                ],
                if (relatedItems.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _sectionHeader('Similar & Recommendations'),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 210,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: relatedItems.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (_, index) {
                        final related = relatedItems[index];
                        return GestureDetector(
                          onTap: () => _openRelated(related),
                          child: SizedBox(
                            width: 124,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: related.posterUrl.isNotEmpty
                                        ? CachedNetworkImage(
                                            imageUrl: related.posterUrl,
                                            width: 124,
                                            fit: BoxFit.cover,
                                            errorWidget: (_, __, ___) =>
                                                const ColoredBox(
                                              color: AppTheme.surfaceHigh,
                                              child: Icon(Icons.movie_outlined,
                                                  color: AppTheme.textSecondary),
                                            ),
                                          )
                                        : const ColoredBox(
                                            color: AppTheme.surfaceHigh,
                                            child: Center(
                                              child: Icon(Icons.movie_outlined,
                                                  color: AppTheme.textSecondary),
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  related.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeTile(MovieEpisode ep) {
    final item = _item;
    final selected = ep.episodeNumber == _episode;
    final thumbUrl = (ep.stillUrl != null && ep.stillUrl!.isNotEmpty)
        ? ep.stillUrl!
        : (item.backdropUrl != null && item.backdropUrl!.isNotEmpty)
            ? item.backdropUrl!
            : item.posterUrl;
    final runtimeLabel = _formatRuntime(ep.runtimeMinutes);

    return GestureDetector(
      onTap: () {
        _selectEpisodeAndPlay(ep.episodeNumber);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primary.withValues(alpha: 0.14)
              : AppTheme.surfaceGlass,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.border,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 112,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: thumbUrl.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: thumbUrl,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => const ColoredBox(
                            color: AppTheme.surfaceHigh,
                            child: Icon(
                              Icons.tv_outlined,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        )
                      : const ColoredBox(
                          color: AppTheme.surfaceHigh,
                          child: Icon(
                            Icons.tv_outlined,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'E${ep.episodeNumber} • ${ep.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (runtimeLabel != null)
                        Text(
                          runtimeLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      if (ep.rating != null)
                        Text(
                          '★ ${ep.rating}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.accent,
                          ),
                        ),
                    ],
                  ),
                  if (ep.overview != null && ep.overview!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      ep.overview!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              if (_autoPlayingEpisode == ep.episodeNumber)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.primary,
                  ),
                )
              else
                const Icon(
                  Icons.play_circle_fill,
                  color: AppTheme.primary,
                  size: 22,
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProviderTile(MoviePlayerCandidate candidate) {
    final isExtracting = _extractingProvider == candidate.provider;
    final lowerStatus = candidate.status.toLowerCase();
    final String badgeText;
    final Color badgeColor;
    if (candidate.hasDirectMedia) {
      badgeText = 'DIRECT';
      badgeColor = AppTheme.success;
    } else if (candidate.isOnline) {
      badgeText = 'ONLINE';
      badgeColor = Colors.tealAccent;
    } else if (lowerStatus == 'offline') {
      badgeText = 'OFFLINE';
      badgeColor = AppTheme.danger;
    } else {
      badgeText = 'UNVERIFIED';
      badgeColor = AppTheme.accent;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceGlass,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(
                      candidate.provider,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: badgeColor.withValues(alpha: 0.45)),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: badgeColor,
                        ),
                      ),
                    ),
                    if (candidate.httpStatus != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceHigh,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Text(
                          'HTTP ${candidate.httpStatus}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  candidate.bestEmbedUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppTheme.primaryGradient,
              borderRadius: BorderRadius.circular(12),
            ),
            child: ElevatedButton(
              onPressed: isExtracting ? null : () => _extractAndPlay(candidate),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: isExtracting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      candidate.hasDirectMedia ? 'Play' : 'Extract & Play',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) => Text(
        title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: AppTheme.textPrimary,
        ),
      );

  Widget _metaChip(String label, {Color? accent}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: accent ?? AppTheme.textPrimary,
          ),
        ),
      );

  Widget _glassCard({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.surfaceGlass,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.border),
        ),
        child: child,
      );

  Widget _errorCard(String message, VoidCallback onRetry) => _glassCard(
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.danger,
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: onRetry,
              child: const Text(
                'Retry',
                style: TextStyle(color: AppTheme.primary),
              ),
            ),
          ],
        ),
      );
}
