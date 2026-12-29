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

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key, required this.repository, required this.serverRepository, required this.library});
  final AniSteamRepository repository;
  final ServerRepository serverRepository;
  final LibraryStore library;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final ScrollController _scrollController = ScrollController();
  FeedType _feed = FeedType.latest;
  AnimeProvider? _lastProvider;
  final List<AnimeItem> _items = [];
  int _page = 1;
  bool _hasNext = true;
  bool _loading = false;
  bool _loadingMore = false;
  int _generation = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lastProvider = widget.library.provider;
    widget.library.addListener(_onProviderChanged);
    _scrollController.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void dispose() {
    widget.library.removeListener(_onProviderChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onProviderChanged() {
    if (_lastProvider != widget.library.provider) {
      _lastProvider = widget.library.provider;
      _load(reset: true);
    }
  }

  void _onScroll() {
    if (!_hasNext || _loadingMore || _loading) return;
    if (_scrollController.position.extentAfter < 360) _load(reset: false);
  }

  Future<void> _load({required bool reset}) async {
    final gen = reset ? ++_generation : _generation;
    final targetPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) { _loading = true; _error = null; _items.clear(); } else { _loadingMore = true; }
    });
    try {
      final result = await widget.repository.getFeed(provider: widget.library.provider, feed: _feed, page: targetPage, forceRefresh: reset);
      if (!mounted || gen != _generation) return;
      setState(() { _items.addAll(result.items); _page = result.page; _hasNext = result.hasNextPage; _loading = false; _loadingMore = false; });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() { _error = e.toString(); _loading = false; _loadingMore = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width >= 900 ? 5 : (width >= 600 ? 3 : 2);
    return Scaffold(
      appBar: AppBar(title: const Text('Browse')),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              children: FeedType.values.map((f) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f.label),
                  selected: _feed == f,
                  onSelected: (_) {
                    if (_feed == f) return;
                    setState(() => _feed = f);
                    _load(reset: true);
                  },
                ),
              )).toList(),
            ),
          ),
          Expanded(
            child: _loading
                ? ShimmerGrid(crossAxisCount: cols)
                : _error != null && _items.isEmpty
                    ? Center(child: FilledButton(onPressed: () => _load(reset: true), child: const Text('Retry')))
                    : RefreshIndicator(
                        color: AppTheme.accent,
                        onRefresh: () => _load(reset: true),
                        child: GridView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 110),
                          itemCount: _items.length + (_loadingMore ? 2 : 0),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, childAspectRatio: 0.66, crossAxisSpacing: 12, mainAxisSpacing: 14),
                          itemBuilder: (_, index) {
                            if (index >= _items.length) return const Center(child: CircularProgressIndicator(color: AppTheme.accent, strokeWidth: 2));
                            final item = _items[index];
                            return AnimeCard(
                              item: item,
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => DetailsScreen(initialItem: item, repository: widget.repository, serverRepository: widget.serverRepository, library: widget.library),
                              )),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
