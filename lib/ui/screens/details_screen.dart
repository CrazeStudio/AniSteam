import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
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

      // Prefetch first HiAnime episode servers matching AniSteam-2 behavior.
      if (!widget.initialItem.isAnimeSalt && details.episodes.isNotEmpty) {
        widget.serverRepository.getServers(anime: details.anime, episode: details.episodes.first).ignore();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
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

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 300,
            pinned: true,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if ((anime.bannerUrl ?? anime.posterUrl).isNotEmpty)
                    CachedNetworkImage(imageUrl: anime.bannerUrl ?? anime.posterUrl, fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh))
                  else
                    Container(color: AppTheme.surfaceHigh),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.35, 1.0], colors: [Colors.transparent, AppTheme.bg]),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              ListenableBuilder(
                listenable: widget.library,
                builder: (_, __) {
                  final status = widget.library.statusFor(widget.initialItem.id);
                  return PopupMenuButton<String>(
                    color: AppTheme.surfaceHigh,
                    icon: Icon(status != null ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, color: status != null ? AppTheme.accent : Colors.white),
                    onSelected: (val) {
                      if (val == 'remove') {
                        widget.library.removeFromWatchlist(widget.initialItem.id);
                      } else {
                        widget.library.setWatchStatus(widget.initialItem, WatchStatus.fromId(val));
                      }
                    },
                    itemBuilder: (_) => [
                      for (final st in WatchStatus.values)
                        PopupMenuItem<String>(
                          value: st.id,
                          child: Row(children: [
                            Icon(status == st ? Icons.check_circle_rounded : Icons.circle_outlined, size: 17, color: status == st ? AppTheme.accent : AppTheme.textSecondary),
                            const SizedBox(width: 8),
                            Text(st.label),
                          ]),
                        ),
                      if (status != null)
                        const PopupMenuItem<String>(
                          value: 'remove',
                          child: Text('Remove from My List', style: TextStyle(color: AppTheme.danger)),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(anime.title.isNotEmpty ? anime.title : widget.initialItem.title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.15)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (anime.type != null) _metaChip(anime.type!),
                    if (anime.status != null) _metaChip(anime.status!),
                    if (anime.year != null) _metaChip(anime.year!),
                    if (anime.rating != null) _metaChip('★ ${anime.rating!}'),
                    _metaChip(anime.provider.label),
                  ]),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: AppTheme.primary, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      onPressed: episodes.isEmpty
                          ? null
                          : () {
                              final resumeIdx = progress == null ? 0 : episodes.indexWhere((e) => e.id == progress.episodeId).clamp(0, episodes.length - 1);
                              _playEpisode(resumeIdx);
                            },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(progress != null ? 'Resume EP ${progress.episodeNumber}' : 'Watch Episode 1'),
                    ),
                  ),
                  if (anime.synopsis != null && anime.synopsis!.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    GestureDetector(
                      onTap: () => setState(() => _expandedSynopsis = !_expandedSynopsis),
                      child: Text(anime.synopsis!, maxLines: _expandedSynopsis ? 40 : 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, height: 1.45, fontSize: 13.5)),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(children: [
                    const Text('Episodes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    if (episodes.isNotEmpty) Text('${episodes.length} total', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12.5)),
                  ]),
                  const SizedBox(height: 12),
                  if (_loading)
                    const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: AppTheme.accent)))
                  else if (_error != null)
                    Column(children: [Text(_error!, style: const TextStyle(color: AppTheme.danger)), const SizedBox(height: 8), FilledButton(onPressed: _loadDetails, child: const Text('Retry'))])
                  else if (episodes.isEmpty)
                    const Text('No episodes listed yet.', style: TextStyle(color: AppTheme.textSecondary))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(episodes.length, (i) {
                        final ep = episodes[i];
                        final isCurrent = progress?.episodeId == ep.id;
                        return InkWell(
                          onTap: () => _playEpisode(i),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 58,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isCurrent ? AppTheme.primary : AppTheme.surfaceHigh,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: isCurrent ? AppTheme.accent : AppTheme.border, width: 0.8),
                            ),
                            child: Text('${ep.number}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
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

  Widget _metaChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: AppTheme.surfaceHigh, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.border)),
        child: Text(label, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontWeight: FontWeight.w600)),
      );
}
