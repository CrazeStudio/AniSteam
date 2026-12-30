import 'dart:async';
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

class _HomeSectionEyebrow extends StatelessWidget {
  const _HomeSectionEyebrow({
    required this.label,
    required this.title,
    required this.subtitle,
  });

  final String label;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: AppTheme.primarySoft,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.8,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 24,
                      height: 1.05,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.8,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _heroController = PageController();
  Timer? _heroTimer;
  Timer? _initFallbackTimer;
  int _heroIndex = 0;
  int _heroCount = 0;
  int _generation = 0;
  bool _hasTriggeredInitialLoad = false;
  AnimeProvider? _lastProvider;
  String? _lastApiBase;

  final Map<FeedType, List<AnimeItem>> _shelves = {};
  final Map<FeedType, bool> _loading = {};
  final Map<FeedType, String?> _errors = {};

  @override
  void initState() {
    super.initState();
    _lastProvider = widget.library.provider;
    _lastApiBase = ApiConfig.baseUrl;
    widget.library.addListener(_onLibraryChanged);
    if (widget.library.isInitialized) {
      _hasTriggeredInitialLoad = true;
      _loadAllShelves();
    } else {
      _initFallbackTimer = Timer(const Duration(milliseconds: 800), () {
        if (!mounted || _hasTriggeredInitialLoad) return;
        _hasTriggeredInitialLoad = true;
        _lastProvider = widget.library.provider;
        _lastApiBase = ApiConfig.baseUrl;
        _loadAllShelves();
      });
    }
    _heroTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted || _heroCount <= 1 || !_heroController.hasClients) return;
      final next = (_heroIndex + 1) % _heroCount;
      _heroController.animateToPage(next, duration: const Duration(milliseconds: 520), curve: Curves.easeOutCubic);
    });
  }

  @override
  void dispose() {
    _heroTimer?.cancel();
    _initFallbackTimer?.cancel();
    _heroController.dispose();
    widget.library.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (!_hasTriggeredInitialLoad && widget.library.isInitialized) {
      _initFallbackTimer?.cancel();
      _hasTriggeredInitialLoad = true;
      _lastProvider = widget.library.provider;
      _lastApiBase = ApiConfig.baseUrl;
      _loadAllShelves();
      return;
    }
    if (_lastProvider != widget.library.provider || _lastApiBase != ApiConfig.baseUrl) {
      _lastProvider = widget.library.provider;
      _lastApiBase = ApiConfig.baseUrl;
      _loadAllShelves(forceRefresh: true);
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadAllShelves({bool forceRefresh = false}) async {
    final gen = ++_generation;
    _heroIndex = 0;
    if (_heroController.hasClients) _heroController.jumpToPage(0);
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
    final heroPool = (topItems.isNotEmpty ? topItems : latestItems).take(6).toList();
    _heroCount = heroPool.length;
    final history = widget.library.history;

    return RefreshIndicator(
      color: AppTheme.primary,
      backgroundColor: AppTheme.surfaceHigh,
      onRefresh: () => _loadAllShelves(forceRefresh: true),
      child: CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            backgroundColor: AppTheme.bg.withValues(alpha: 0.7),
            title: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.asset('assets/icon/anisteam-oled-icon.png', width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: 32, height: 32, decoration: BoxDecoration(gradient: AppTheme.primaryGradient, borderRadius: BorderRadius.circular(9)), child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20)))),
              const SizedBox(width: 9),
              const Text('ANISTEAM', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
            ]),
            actions: [
              _providerPill(),
              IconButton(
                icon: const Icon(Icons.search_rounded),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SearchScreen(repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
                )),
              ),
              const SizedBox(width: 6),
            ],
          ),
          if (heroPool.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _HomeSectionEyebrow(label: 'FEATURED', title: 'Spotlight', subtitle: 'Stories worth your time')),
            SliverToBoxAdapter(child: _heroShowcase(heroPool)),
          ],
          if (history.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 20, 16, 10),
                child: Row(
                  children: [
                    SizedBox(width: 4, height: 18, child: DecoratedBox(decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.all(Radius.circular(4))))),
                    SizedBox(width: 8),
                    Text('Continue Watching', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(child: _continueWatchingShelf(history)),
          ],
          for (final feed in FeedType.values)
            if (feed != FeedType.top || heroPool.isEmpty) ...[
              SliverToBoxAdapter(child: _shelfHeader(feed)),
              SliverToBoxAdapter(child: _shelfBody(feed)),
            ],
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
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
                  Icon(p == current ? Icons.check_circle_rounded : Icons.circle_outlined, size: 17, color: p == current ? AppTheme.primary : AppTheme.textSecondary),
                  const SizedBox(width: 8),
                  Text(p.label),
                ]),
              ))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 6, height: 6, decoration: const BoxDecoration(color: AppTheme.success, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(current == AnimeProvider.all ? 'ALL' : current.label.toUpperCase(), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppTheme.textPrimary, letterSpacing: 0.6)),
          const Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: AppTheme.textSecondary),
        ]),
      ),
    );
  }

  Widget _heroShowcase(List<AnimeItem> items) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Column(
        children: [
          SizedBox(
            height: (MediaQuery.sizeOf(context).width * 0.92).clamp(300.0, 390.0).toDouble(),
            child: PageView.builder(
              controller: _heroController,
              itemCount: items.length,
              onPageChanged: (i) => setState(() => _heroIndex = i),
              itemBuilder: (_, i) {
                final item = items[i];
                final saved = widget.library.isSaved(item.id);
                return ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CachedNetworkImage(
                        imageUrl: item.bannerUrl ?? item.posterUrl,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.4, 1.0],
                            colors: [Color(0x40060608), Color(0x14060608), Color(0xF5060608)],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 18,
                        right: 18,
                        bottom: 18,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(gradient: AppTheme.primaryGradient, borderRadius: BorderRadius.circular(999)),
                                  child: Text('#${i + 1} TRENDING', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.7)),
                                ),
                                if (item.rating != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(999)),
                                    child: Text('★ ${item.rating}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.accent)),
                                  ),
                                if (item.year != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(999)),
                                    child: Text(item.year!, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w900, height: 1.08, letterSpacing: -0.7),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(gradient: AppTheme.primaryGradient, borderRadius: BorderRadius.circular(14)),
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        shadowColor: Colors.transparent,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 13),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                      ),
                                      onPressed: () => _openDetails(item),
                                      icon: const Icon(Icons.play_arrow_rounded, size: 22),
                                      label: const Text('Watch Now', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                IconButton.filledTonal(
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                                    padding: const EdgeInsets.all(13),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  ),
                                  onPressed: () => widget.library.toggleWatchlist(item),
                                  icon: Icon(saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined, color: saved ? AppTheme.primary : Colors.white),
                                ),
                              ],
                            ),
                          ],
                        ),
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
                  duration: const Duration(milliseconds: 240),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: _heroIndex == i ? 22 : 6,
                  height: 5,
                  decoration: BoxDecoration(
                    color: _heroIndex == i ? AppTheme.primary : AppTheme.border,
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

  Widget _continueWatchingShelf(List<WatchProgress> history) {
    return SizedBox(
      height: 145,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemCount: history.length.clamp(0, 12),
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) {
          final p = history[i];
          return InkWell(
            onTap: () => _openDetails(p.anime),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 224,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.border, width: 0.7),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(imageUrl: p.anime.bannerUrl ?? p.anime.posterUrl, fit: BoxFit.cover, errorWidget: (_, __, ___) => Container(color: AppTheme.surfaceHigh)),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x22060608), Color(0xE8060608)]),
                      ),
                    ),
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.9), shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('EPISODE ${p.episodeNumber}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppTheme.accent, letterSpacing: 0.7)),
                          const SizedBox(height: 2),
                          Text(p.anime.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(value: p.ratio, minHeight: 3.5, backgroundColor: Colors.white12, valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.primary)),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _shelfHeader(FeedType feed) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 8, 10),
        child: Row(
          children: [
            const SizedBox(width: 4, height: 22, child: DecoratedBox(decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.all(Radius.circular(4))))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(feed.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: AppTheme.textPrimary)),
                Text(feed.subtitle, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
              ]),
            ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 18, color: AppTheme.textSecondary),
              onPressed: () => _loadShelf(feed, forceRefresh: true),
            ),
            TextButton(onPressed: widget.onSeeAll, child: const Text('See all', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.primarySoft))),
          ],
        ),
      );

  Widget _shelfBody(FeedType feed) {
    final isLoading = _loading[feed] ?? true;
    final error = _errors[feed];
    final items = _shelves[feed] ?? const [];
    final isRanked = feed == FeedType.top;

    if (isLoading) return const ShimmerShelf();
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.cloud_off_rounded, color: AppTheme.danger),
            title: const Text('Could not load shelf', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text(error, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            trailing: TextButton(onPressed: () => _loadShelf(feed, forceRefresh: true), child: const Text('Retry')),
          ),
        ),
      );
    }
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.inbox_rounded, color: AppTheme.textSecondary),
            title: Text('No titles returned for ${widget.library.provider.label}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: Text('API: ${ApiConfig.baseUrl}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            trailing: TextButton(onPressed: () => _loadShelf(feed, forceRefresh: true), child: const Text('Retry')),
          ),
        ),
      );
    }
    return SizedBox(
      height: isRanked ? 225 : 220,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => SizedBox(width: isRanked ? 16 : 12),
        itemBuilder: (_, i) => SizedBox(
          width: isRanked ? 156 : 134,
          child: AnimeCard(
            item: items[i],
            rank: isRanked ? i + 1 : null,
            onTap: () => _openDetails(items[i]),
          ),
        ),
      ),
    );
  }
}
