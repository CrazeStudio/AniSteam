import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/api/jikan_service.dart';
import '../../core/config/api_config.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import 'player_screen.dart';

class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key, required this.initialItem, required this.repository, required this.serverRepository, required this.library});
  final AnimeItem initialItem;
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  AnimeDetails? _details;
  bool _loading = true;
  bool _expandedSynopsis = false;
  String? _error;
  final JikanService _jikan = JikanService();
  JikanAnimeMeta? _jikanMeta;
  Map<int, JikanEpisodeMeta> _jikanEpisodes = const {};

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    setState(() { _loading = true; _error = null; });
    try {
      final details = await widget.repository.getDetails(item: widget.initialItem);
      if (!mounted) return;
      setState(() { _details = details; _loading = false; });
      _enrichWithJikan(details.anime.title.isNotEmpty ? details.anime.title : widget.initialItem.title);
      if (!widget.initialItem.isAnimeSalt && details.episodes.isNotEmpty) {
        widget.serverRepository.getServers(anime: details.anime, episode: details.episodes.first).ignore();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _enrichWithJikan(String title) async {
    final meta = await _jikan.fetchAnimeMeta(title);
    if (!mounted || meta == null) return;
    setState(() => _jikanMeta = meta);
    final eps = await _jikan.fetchEpisodesMeta(meta.malId);
    if (!mounted || eps.isEmpty) return;
    setState(() => _jikanEpisodes = eps);
  }

  void _playEpisode(int index) {
    final details = _details;
    if (details == null || details.episodes.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(
        anime: details.anime.id.isNotEmpty ? details.anime : widget.initialItem,
        episodes: details.episodes,
        initialIndex: index,
        serverRepository: widget.serverRepository,
        library: widget.library,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final anime = _details?.anime ?? widget.initialItem;
    final episodes = _details?.episodes ?? const <EpisodeItem>[];
    final progress = widget.library.progressFor(widget.initialItem.id);
    final jikan = _jikanMeta;
    final heroPoster = (jikan?.posterUrl?.isNotEmpty == true) ? jikan!.posterUrl! : anime.posterUrl;
    final heroBanner = (jikan?.bannerUrl?.isNotEmpty == true) ? jikan!.bannerUrl! : ((anime.bannerUrl?.isNotEmpty == true) ? anime.bannerUrl! : heroPoster);
    final displayRating = (anime.rating?.isNotEmpty == true) ? anime.rating : (jikan?.score?.toStringAsFixed(1));
    final displayYear = (anime.year?.isNotEmpty == true) ? anime.year : jikan?.year?.toString();
    final displayStatus = (anime.status?.isNotEmpty == true) ? anime.status : jikan?.status;
    final displaySynopsis = (anime.synopsis?.isNotEmpty == true) ? anime.synopsis : jikan?.synopsis;
    final displayGenres = anime.genres.isNotEmpty ? anime.genres : (jikan?.genres ?? const <String>[]);
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 330,
            pinned: true,
            backgroundColor: AppTheme.bg,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (heroBanner.isNotEmpty)
                    CachedNetworkImage(imageUrl: heroBanner, fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh))
                  else
                    Container(color: AppTheme.surfaceHigh),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.15, 1.0], colors: [Color(0x55060608), AppTheme.bg]),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          width: 96,
                          height: 140,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 1),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: CachedNetworkImage(imageUrl: heroPoster, fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh)),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (displayRating != null)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(color: AppTheme.accent.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(999)),
                                  child: Text('★ $displayRating', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.accent)),
                                ),
                              Text(
                                anime.title.isNotEmpty ? anime.title : widget.initialItem.title,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, height: 1.1, letterSpacing: -0.5),
                              ),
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
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (anime.type != null) _metaChip(anime.type!),
                    if (displayStatus != null && displayStatus.isNotEmpty) _metaChip(displayStatus),
                    if (displayYear != null && displayYear.isNotEmpty) _metaChip(displayYear),
                    _metaChip(anime.provider.label),
                  ]),
                  if (displayGenres.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: displayGenres.map((g) => _metaChip(g)).toList(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: AppTheme.primaryGradient, borderRadius: BorderRadius.circular(16)),
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        onPressed: episodes.isEmpty
                            ? null
                            : () {
                                final resumeIdx = progress == null ? 0 : episodes.indexWhere((e) => e.id == progress.episodeId).clamp(0, episodes.length - 1);
                                _playEpisode(resumeIdx);
                              },
                        icon: const Icon(Icons.play_arrow_rounded, size: 24),
                        label: Text(progress != null ? 'Resume Episode ${progress.episodeNumber}' : 'Start Watching', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  ListenableBuilder(
                    listenable: widget.library,
                    builder: (_, __) {
                      final status = widget.library.statusFor(widget.initialItem.id);
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: WatchStatus.values.map((st) {
                            final active = status == st;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(st.label),
                                selected: active,
                                onSelected: (_) {
                                  if (active) {
                                    widget.library.removeFromWatchlist(widget.initialItem.id);
                                  } else {
                                    widget.library.setWatchStatus(widget.initialItem, st);
                                  }
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      );
                    },
                  ),
                  if (displaySynopsis != null && displaySynopsis.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    GestureDetector(
                      onTap: () => setState(() => _expandedSynopsis = !_expandedSynopsis),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: AppTheme.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.border, width: 0.7)),
                        child: Text(displaySynopsis, maxLines: _expandedSynopsis ? 40 : 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, height: 1.5, fontSize: 13.5)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Row(children: [
                    const SizedBox(width: 4, height: 18, child: DecoratedBox(decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.all(Radius.circular(4))))),
                    const SizedBox(width: 8),
                    const Text('Episodes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    if (episodes.isNotEmpty) Text('${episodes.length} total', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 12),
                  if (_loading)
                    const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: AppTheme.primary)))
                  else if (_error != null)
                    Column(children: [Text(_error!, style: const TextStyle(color: AppTheme.danger)), const SizedBox(height: 8), FilledButton(onPressed: _loadDetails, child: const Text('Retry'))])
                  else if (episodes.isEmpty)
                    const Text('No episodes listed yet.', style: TextStyle(color: AppTheme.textSecondary))
                  else
                    Column(
                      children: List.generate(episodes.length, (i) {
                        final ep = episodes[i];
                        final isCurrent = progress?.episodeId == ep.id;
                        final jikanEp = _jikanEpisodes[ep.number];
                        final thumbUrl = (jikanEp?.thumbnailUrl?.isNotEmpty == true)
                            ? jikanEp!.thumbnailUrl!
                            : heroBanner;
                        final epTitle = (jikanEp?.title?.isNotEmpty == true)
                            ? jikanEp!.title!
                            : ep.displayTitle;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: InkWell(
                            onTap: () => _playEpisode(i),
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isCurrent ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.surface,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: isCurrent ? AppTheme.primary : AppTheme.border, width: isCurrent ? 1.1 : 0.7),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: SizedBox(
                                      width: 128,
                                      child: AspectRatio(
                                        aspectRatio: 16 / 9,
                                        child: thumbUrl.isNotEmpty
                                            ? CachedNetworkImage(
                                                imageUrl: thumbUrl,
                                                fit: BoxFit.cover,
                                                errorWidget: (_, __, ___) => (heroPoster.isNotEmpty && heroPoster != thumbUrl)
                                                    ? CachedNetworkImage(
                                                        imageUrl: heroPoster,
                                                        fit: BoxFit.cover,
                                                        errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh),
                                                      )
                                                    : Container(color: AppTheme.surfaceHigh),
                                              )
                                            : Container(color: AppTheme.surfaceHigh),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              'EP ${ep.number}',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                                color: isCurrent ? AppTheme.primary : AppTheme.textSecondary,
                                              ),
                                            ),
                                            if (jikanEp?.isFiller == true) ...[
                                              const SizedBox(width: 6),
                                              _epBadge('FILLER', const Color(0xFFFFB74D)),
                                            ],
                                            if (jikanEp?.isRecap == true) ...[
                                              const SizedBox(width: 6),
                                              _epBadge('RECAP', AppTheme.textSecondary),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          epTitle,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.play_circle_fill_rounded,
                                    color: isCurrent ? AppTheme.primary : AppTheme.textSecondary,
                                    size: 28,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _epBadge(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.45), width: 0.6),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: color, letterSpacing: 0.3),
        ),
      );

  Widget _metaChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: AppTheme.surfaceHigh, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.border, width: 0.7)),
        child: Text(label, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w700)),
      );
}
