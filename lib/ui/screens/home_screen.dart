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
  const HomeScreen({super.key, required this.repository, required this.serverRepository, required this.library, this.onSeeAll});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;
  final VoidCallback? onSeeAll;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _heroController = PageController();
  int _heroIndex = 0;
  int _generation = 0;
  AnimeProvider? _lastProvider;

  final Map<FeedType, List<AnimeItem>> _shelves = {};
  final Map<FeedType, bool> _loading = {};
  final Map<FeedType, String?> _errors = {};

  @override
  void initState() {
    super.initState();
    _lastProvider = widget.library.provider;
    widget.library.addListener(_onLibraryChanged);
    _loadAllShelves();
  }

  @override
  void dispose() {
    _heroController.dispose();
    widget.library.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (_lastProvider != widget.library.provider) {
      _lastProvider = widget.library.provider;
      _loadAllShelves(forceRefresh: true);
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadAllShelves({bool forceRefresh = false}) async {
    final gen = ++_generation;
    for (final feed in FeedType.values) {
      _loadShelf(feed, gen: gen, forceRefresh: forceRefresh);
    }
  }

  Future<void> _loadShelf(FeedType feed, {int? gen, bool forceRefresh = false}) async {
    final activeGen = gen ?? _generation;
    setState(() {
      _loading[feed] = true;
      _errors[feed] = null;
    });
    try {
      final res = await widget.repository.getFeed(provider: widget.library.provider, feed: feed, forceRefresh: forceRefresh);
      if (!mounted || activeGen != _generation) return;
      setState(() {
        _shelves[feed] = res.items;
        _loading[feed] = false;
      });
    } catch (e) {
      if (!mounted || activeGen != _generation) return;
      setState(() {
        _errors[feed] = e.toString();
        _loading[feed] = false;
      });
    }
  }

  void _openDetails(AnimeItem item) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DetailsScreen(initialItem: item, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final topItems = _shelves[FeedType.top] ?? const [];
    final latestItems = _shelves[FeedType.latest] ?? const [];
    final heroPool = (topItems.isNotEmpty ? topItems : latestItems).take(5).toList();
    final history = widget.library.history;

    return RefreshIndicator(
      color: AppTheme.accent,
      backgroundColor: AppTheme.surfaceHigh,
      onRefresh: () => _loadAllShelves(forceRefresh: true),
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
          if (heroPool.isNotEmpty) SliverToBoxAdapter(child: _heroCarousel(heroPool)),
          if (history.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 18, 16, 10),
                child: Text('Continue Watching', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
              ),
            ),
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
          for (final feed in FeedType.values) ...[
            SliverToBoxAdapter(child: _shelfHeader(feed)),
            SliverToBoxAdapter(child: _shelfBody(feed)),
          ],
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
      itemBuilder: (_) => AnimeProvider.values
          .map((p) => PopupMenuItem<AnimeProvider>(
                value: p,
                child: Row(children: [
                  Icon(p == current ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 18, color: p == current ? AppTheme.accent : AppTheme.textSecondary),
                  const SizedBox(width: 8),
                  Text(p.label),
                ]),
              ))
          .toList(),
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

  Widget _heroCarousel(List<AnimeItem> items) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        children: [
          SizedBox(
            height: 245,
            child: PageView.builder(
              controller: _heroController,
              itemCount: items.length,
              onPageChanged: (i) => setState(() => _heroIndex = i),
              itemBuilder: (_, i) {
                final item = items[i];
                final saved = widget.library.isSaved(item.id);
                return ClipRRect(
                  borderRadius: BorderRadius.circular(20),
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
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
                              label: const Text('Watch now'),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(foregroundColor: saved ? AppTheme.accent : Colors.white, side: BorderSide(color: Colors.white.withValues(alpha: 0.25)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                              onPressed: () => widget.library.toggleWatchlist(item),
                              icon: Icon(saved ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, size: 18),
                              label: Text(saved ? 'Saved' : 'My List'),
                            ),
                          ]),
                        ]),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (items.length > 1) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                items.length,
                (i) => AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: _heroIndex == i ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: _heroIndex == i ? AppTheme.accent : AppTheme.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _shelfHeader(FeedType feed) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(feed.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
                Text(feed.subtitle, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
              ]),
            ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 18, color: AppTheme.textSecondary),
              onPressed: () => _loadShelf(feed, forceRefresh: true),
            ),
            TextButton(onPressed: widget.onSeeAll, child: const Text('See all', style: TextStyle(fontSize: 12.5, color: AppTheme.accent))),
          ],
        ),
      );

  Widget _shelfBody(FeedType feed) {
    final isLoading = _loading[feed] ?? true;
    final error = _errors[feed];
    final items = _shelves[feed] ?? const [];

    if (isLoading) return const ShimmerShelf();
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.cloud_off_rounded, color: AppTheme.danger),
            title: const Text('Could not load shelf', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text(error, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            trailing: TextButton(onPressed: () => _loadShelf(feed, forceRefresh: true), child: const Text('Retry')),
          ),
        ),
      );
    }
    if (items.isEmpty) {
      return const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14), child: Text('No titles available right now.', style: TextStyle(color: AppTheme.textSecondary)));
    }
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
}
