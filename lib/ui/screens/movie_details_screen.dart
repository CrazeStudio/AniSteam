import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/api/mission_movie_api.dart';
import '../../core/api/playback_quality_resolver.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import 'player_screen.dart';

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
  List<MoviePlayerCandidate> _candidates = const [];
  bool _loadingDetails = true;
  bool _loadingProviders = true;
  String? _detailsError;
  String? _providersError;
  String? _extractingProvider;
  String? _inlineNotice;

  int _season = 1;
  int _episode = 1;

  MovieItem get _item => _details?.item ?? widget.initialItem;
  int get _maxSeasons {
    final count = _details?.seasonCount ?? 1;
    return count > 0 ? count : 1;
  }

  @override
  void initState() {
    super.initState();
    _loadDetails();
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailsError = e.toString();
        _loadingDetails = false;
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
      );
      if (!mounted) return;
      setState(() {
        _candidates = list;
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

  Future<void> _extractAndPlay(MoviePlayerCandidate candidate) async {
    setState(() {
      _extractingProvider = candidate.provider;
      _inlineNotice = null;
    });

    try {
      final sources = await PlaybackQualityResolver.resolveAllQualities(
        candidate.embedUrl,
      );
      if (!mounted) return;

      final hasDirect = sources.any((src) => !src.isEmbed && src.url.isNotEmpty);
      if (hasDirect) {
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
        final episodeItem = EpisodeItem(
          id: item.isTv
              ? 'movie_${item.id}_s${_season}_e$_episode'
              : 'movie_${item.id}',
          number: item.isTv ? _episode : 1,
          title: item.isTv ? 'S$_season E$_episode' : item.title,
          url: candidate.embedUrl,
        );
        final tempServer = ServerEntry(
          id: candidate.provider,
          name: candidate.provider,
          type: 'sub',
          embed: candidate.embedUrl,
        );
        // Launch PlayerScreen directly through existing extraction & quality pipeline.
        debugPrint('Launching PlayerScreen with server: ${tempServer.name}');
        setState(() => _extractingProvider = null);
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PlayerScreen(
              anime: anime,
              episodes: [episodeItem],
              initialIndex: 0,
              serverRepository: widget.serverRepository,
              library: widget.library,
            ),
          ),
        );
        return;
      }

      final preview = candidate.embedUrl.length > 72
          ? '${candidate.embedUrl.substring(0, 72)}...'
          : candidate.embedUrl;
      final message =
          '${candidate.provider} returned an unverified embed without a direct stream: $preview';
      setState(() {
        _extractingProvider = null;
        _inlineNotice = message;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.surfaceHigh,
          content: Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppTheme.textPrimary),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message =
          '${candidate.provider} extraction returned no direct stream ($e)';
      setState(() {
        _extractingProvider = null;
        _inlineNotice = message;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.surfaceHigh,
          content: Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppTheme.textPrimary),
          ),
        ),
      );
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
                  _sectionHeader('Episode Selector'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _stepperCard(
                          label: 'Season',
                          value: _season,
                          onDecrement: _season > 1
                              ? () {
                                  setState(() => _season--);
                                  _loadCandidates();
                                }
                              : null,
                          onIncrement: _season < _maxSeasons
                              ? () {
                                  setState(() => _season++);
                                  _loadCandidates();
                                }
                              : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _stepperCard(
                          label: 'Episode',
                          value: _episode,
                          onDecrement: _episode > 1
                              ? () {
                                  setState(() => _episode--);
                                  _loadCandidates();
                                }
                              : null,
                          onIncrement: _episode < 30
                              ? () {
                                  setState(() => _episode++);
                                  _loadCandidates();
                                }
                              : null,
                        ),
                      ),
                    ],
                  ),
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

  Widget _buildProviderTile(MoviePlayerCandidate candidate) {
    final isExtracting = _extractingProvider == candidate.provider;
    final badgeText = candidate.playbackConfirmed ? 'DIRECT' : 'UNVERIFIED';
    final badgeColor =
        candidate.playbackConfirmed ? AppTheme.success : AppTheme.accent;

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
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        candidate.provider,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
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
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  candidate.embedUrl,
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
                  : const Text(
                      'Extract & Play',
                      style: TextStyle(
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

  Widget _stepperCard({
    required String label,
    required int value,
    VoidCallback? onDecrement,
    VoidCallback? onIncrement,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceGlass,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          Row(
            children: [
              IconButton(
                onPressed: onDecrement,
                icon: const Icon(Icons.remove_circle_outline, size: 20),
                color: AppTheme.textPrimary,
                disabledColor: AppTheme.textSecondary.withValues(alpha: 0.4),
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(4),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  '$value',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                onPressed: onIncrement,
                icon: const Icon(Icons.add_circle_outline, size: 20),
                color: AppTheme.primary,
                disabledColor: AppTheme.textSecondary.withValues(alpha: 0.4),
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(4),
              ),
            ],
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
