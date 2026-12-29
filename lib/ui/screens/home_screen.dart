import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/config/api_config.dart';
import '../../core/models/anime_models.dart';
import '../../core/repo/anisteam_repository.dart';
import '../../core/repo/library_store.dart';
import '../../core/repo/server_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/anime_card.dart';
import '../widgets/shimmer_shelves.dart';
import 'details_screen.dart';
import 'search_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _generation = 0;
  AnimeProvider? _lastProvider;
  bool _loading = true;
  String? _error;
  List<AnimeItem> _latest = const [];
  List<AnimeItem> _top = const [];
  List<AnimeItem> _catalogue = const [];

  @override
  void initState() {
    super.initState();
    _lastProvider = widget.library.provider;
    widget.library.addListener(_onLibraryChanged);
    _loadFeeds();
  }

  @override
  void dispose() {
    widget.library.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (_lastProvider != widget.library.provider) {
      _lastProvider = widget.library.provider;
      _loadFeeds(forceRefresh: true);
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadFeeds({bool forceRefresh = false}) async {
    final gen = ++_generation;
    final provider = widget.library.provider;
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        widget.repository.getFeed(provider: provider, feed: FeedType.latest, forceRefresh: forceRefresh),
        widget.repository.getFeed(provider: provider, feed: FeedType.top, forceRefresh: forceRefresh),
        widget.repository.getFeed(provider: provider, feed: FeedType.catalogue, forceRefresh: forceRefresh),
      ]);
      if (!mounted || gen != _generation) return;
      setState(() { _latest = results[0].items; _top = results[1].items; _catalogue = results[2].items; _loading = false; });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _openDetails(AnimeItem item) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DetailsScreen(initialItem: item, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final featured = _top.isNotEmpty ? _top.first : (_latest.isNotEmpty ? _latest.first : null);
    final history = widget.library.history;
    return RefreshIndicator(
      color: AppTheme.accent,
      backgroundColor: AppTheme.surfaceHigh,
      onRefresh: () => _loadFeeds(forceRefresh: true),
      child: CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            title: Row(children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(gradient: const LinearGradient(colors: [AppTheme.primary, AppTheme.accent]), borderRadius: BorderRadius.circular(9)),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              const Text('AniSteam'),
            ]),
            actions: [
              _providerPill(),
              IconButton(
                icon: const Icon(Icons.search_rounded),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SearchScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
                )),
              ),
              const SizedBox(width: 4),
            ],
          ),
          if (featured != null) SliverToBoxAdapter(child: _heroBanner(featured)),
          if (_error != null && _latest.isEmpty && _top.isEmpty) SliverToBoxAdapter(child: _errorState()),
          if (history.isNotEmpty) ...[
            _sectionHeader('Continue Watching'),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 210,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: history.length.clamp(0, 12),
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final p = history[i];
                    return SizedBox(width: 132, child: AnimeCard(item: p.anime, episodeBadge: 'EP ${p.episodeNumber}', progressRatio: p.ratio, onTap: () => _openDetails(p.anime)));
                  },
                ),
              ),
            ),
          ],
          _sectionHeader('Latest Episodes'),
          SliverToBoxAdapter(child: _loading ? const ShimmerShelf() : _shelf(_latest)),
          _sectionHeader('Top Anime'),
          SliverToBoxAdapter(child: _loading ? const ShimmerShelf() : _shelf(_top)),
          _sectionHeader('Catalogue'),
          SliverToBoxAdapter(child: _loading ? const ShimmerShelf() : _shelf(_catalogue)),
          const SliverToBoxAdapter(child: SizedBox(height: 110)),
        ],
      ),
    );
  }

  Widget _providerPill() {
    final current = widget.library.provider;
    return PopupMenuButton<AnimeProvider>(
      initialValue: current,
      color: AppTheme.surfaceHigh,
      onSelected: (next) => widget.library.setProvider(next),
      itemBuilder: (_) => AnimeProvider.values.map((p) => PopupMenuItem<AnimeProvider>(
        value: p,
        child: Row(children: [
          Icon(p == current ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 18, color: p == current ? AppTheme.accent : AppTheme.textSecondary),
          const SizedBox(width: 8),
          Text(p.label),
        ]),
      )).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: AppTheme.surfaceHigh, borderRadius: BorderRadius.circular(999), border: Border.all(color: AppTheme.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(current.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.accent)),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: AppTheme.textSecondary),
        ]),
      ),
    );
  }

  Widget _heroBanner(AnimeItem item) {
    final saved = widget.library.isSaved(item.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          height: 240,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(imageUrl: item.bannerUrl ?? item.posterUrl, fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh)),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.2, 1.0], colors: [Color(0x22090A0F), Color(0xF0090A0F)]),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(999)),
                      child: const Text('FEATURED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                    ),
                    const SizedBox(height: 6),
                    Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, height: 1.15)),
                    const SizedBox(height: 10),
                    Row(children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                        onPressed: () => _openDetails(item),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Watch Now'),
                      ),
                      const SizedBox(width: 10),
                      IconButton.filledTonal(
                        style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.14)),
                        onPressed: () => widget.library.toggleWatchlist(item),
                        icon: Icon(saved ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, color: saved ? AppTheme.accent : Colors.white),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) => SliverToBoxAdapter(
        child: Padding(padding: const EdgeInsets.fromLTRB(16, 18, 16, 10), child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.textPrimary, letterSpacing: -0.2))),
      );

  Widget _shelf(List<AnimeItem> items) {
    if (items.isEmpty) return const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 18), child: Text('No titles available right now.', style: TextStyle(color: AppTheme.textSecondary)));
    return SizedBox(
      height: 215,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) => SizedBox(width: 132, child: AnimeCard(item: items[i], onTap: () => _openDetails(items[i]))),
      ),
    );
  }

  Widget _errorState() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          const Icon(Icons.cloud_off_rounded, color: AppTheme.danger, size: 42),
          const SizedBox(height: 10),
          Text(_error ?? 'Unable to load feeds', textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textSecondary)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _loadFeeds(forceRefresh: true), child: const Text('Retry')),
        ]),
      );
}
